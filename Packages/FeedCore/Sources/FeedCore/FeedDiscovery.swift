import Foundation

public struct DiscoveredFeed: Sendable, Hashable, Identifiable {
    public var feedURL: URL
    public var title: String
    public var siteURL: URL?
    public var itemCount: Int

    public var id: URL { feedURL }
}

public enum FeedDiscoveryError: Error, Equatable, LocalizedError {
    case invalidInput
    case noFeedFound

    public var errorDescription: String? {
        switch self {
        case .invalidInput: String(localized: "Das sieht nicht nach einer Web-Adresse aus.")
        case .noFeedFound: String(localized: "Unter dieser Adresse wurde kein Feed gefunden.")
        }
    }
}

extension URL {
    /// iOS blockiert unverschlüsselte Abrufe, eine http-Adresse könnte also nie laden – mit https klappt es fast immer.
    var upgradedToHTTPS: URL {
        guard scheme?.lowercased() == "http", var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else { return self }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url ?? self
    }
}

/// Findet zu einer beliebigen URL die passenden Feeds.
public struct FeedDiscovery: Sendable {
    public static let commonPaths = ["/feed", "/rss", "/atom.xml", "/index.xml", "/feed.xml", "/rss.xml"]

    private let http: any HTTPClient

    public init(http: any HTTPClient = URLSessionHTTPClient()) {
        self.http = http
    }

    public func discover(_ input: String) async throws -> [DiscoveredFeed] {
        guard let url = Self.normalizedURL(from: input) else { throw FeedDiscoveryError.invalidInput }

        // 1. Bekannte Plattformen direkt abbilden.
        for candidate in Self.platformFeedURLs(for: url) {
            if let feed = try await validate(candidate) { return [feed] }
        }

        // 2. Die Adresse selbst – vielleicht ist es schon ein Feed, sonst HTML mit <link rel="alternate">.
        let response = try? await http.send(URLRequest(url: url))
        if let response, (200..<300).contains(response.statusCode) {
            if let feed = Self.discoveredFeed(from: response.data, url: response.url) {
                return [feed]
            }
            let html = String(decoding: response.data, as: UTF8.self)
            let linked = Self.alternateFeedLinks(in: html, baseURL: response.url)
            var found: [DiscoveredFeed] = []
            for candidate in linked {
                if let feed = try await validate(candidate) { found.append(feed) }
            }
            if !found.isEmpty { return found }
        }

        // 3. Gängige Pfade ausprobieren.
        let base = (response?.url ?? url)
        for path in Self.commonPaths {
            guard let candidate = URL(string: path, relativeTo: base)?.absoluteURL else { continue }
            if let feed = try await validate(candidate) { return [feed] }
        }

        throw FeedDiscoveryError.noFeedFound
    }

    private func validate(_ url: URL) async throws -> DiscoveredFeed? {
        try Task.checkCancellation()
        guard let response = try? await http.send(URLRequest(url: url)),
              (200..<300).contains(response.statusCode)
        else { return nil }
        return Self.discoveredFeed(from: response.data, url: response.url)
    }

    private static func discoveredFeed(from data: Data, url: URL) -> DiscoveredFeed? {
        guard let feed = try? FeedParser.parse(data, feedURL: url) else { return nil }
        return DiscoveredFeed(
            feedURL: url,
            title: feed.title ?? feed.siteURL?.host() ?? url.host() ?? url.absoluteString,
            siteURL: feed.siteURL,
            itemCount: feed.items.count
        )
    }

    // MARK: - Reine Hilfsfunktionen

    /// Ergänzt fehlendes Schema, akzeptiert nur http(s).
    static func normalizedURL(from input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if text.hasPrefix("feed://") { text = "https://" + text.dropFirst("feed://".count) }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text),
              url.scheme == "http" || url.scheme == "https",
              let host = url.host(), host.contains(".")
        else { return nil }
        return url.upgradedToHTTPS
    }

    /// Feeds bekannter Plattformen, die sich ohne HTML-Suche ableiten lassen.
    static func platformFeedURLs(for url: URL) -> [URL] {
        guard let host = url.host()?.lowercased() else { return [] }
        let components = url.pathComponents.filter { $0 != "/" }

        // YouTube: /channel/<ID>. Für @handle hilft das <link rel="alternate"> im HTML.
        if host.hasSuffix("youtube.com"), components.count >= 2, components[0] == "channel" {
            return [URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(components[1])")].compactMap(\.self)
        }
        if host.hasSuffix("youtube.com"), components.first == "playlist",
           let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "list" })?.value {
            return [URL(string: "https://www.youtube.com/feeds/videos.xml?playlist_id=\(list)")].compactMap(\.self)
        }

        // Reddit: /r/<sub> → /r/<sub>/.rss
        if host.hasSuffix("reddit.com"), components.count >= 2, components[0] == "r" {
            return [URL(string: "https://www.reddit.com/r/\(components[1])/.rss")].compactMap(\.self)
        }

        // Bluesky: /profile/<handle> → /profile/<handle>/rss
        if host == "bsky.app", components.count >= 2, components[0] == "profile" {
            return [URL(string: "https://bsky.app/profile/\(components[1])/rss")].compactMap(\.self)
        }

        // Mastodon (beliebige Instanz): /@user → /@user.rss
        if components.count == 1, components[0].hasPrefix("@"), components[0].count > 1, !components[0].hasSuffix(".rss") {
            return [URL(string: "https://\(host)/\(components[0]).rss")].compactMap(\.self)
        }

        return []
    }

    /// `<link rel="alternate" type="application/rss+xml|atom+xml|feed+json" href="…">` im HTML.
    static func alternateFeedLinks(in html: String, baseURL: URL) -> [URL] {
        let feedTypes = ["application/rss+xml", "application/atom+xml", "application/feed+json", "application/json", "application/rdf+xml"]
        var urls: [URL] = []
        for match in html.matches(of: /(?i)<link\b[^>]*>/) {
            let tag = String(match.0)
            let attributes = Self.attributes(of: tag)
            guard attributes["rel"]?.lowercased().split(separator: " ").contains("alternate") == true,
                  let type = attributes["type"]?.lowercased(), feedTypes.contains(type),
                  let href = attributes["href"],
                  let url = URL(string: HTMLText.decodeEntities(href), relativeTo: baseURL)?.absoluteURL,
                  !urls.contains(url)
            else { continue }
            // Kommentar-Feeds sind selten gemeint.
            if let title = attributes["title"]?.lowercased(), title.contains("comment") || title.contains("kommentar") { continue }
            urls.append(url)
        }
        return urls
    }

    private static func attributes(of tag: String) -> [String: String] {
        var result: [String: String] = [:]
        for match in tag.matches(of: /([a-zA-Z-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/) {
            let value = match.2 ?? match.3 ?? ""
            result[match.1.lowercased()] = String(value)
        }
        return result
    }
}
