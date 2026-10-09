import Foundation
import Storage

public enum FeedFetchError: Error, Equatable, LocalizedError {
    case httpStatus(Int)
    case notAFeed

    public var errorDescription: String? {
        switch self {
        case .httpStatus(let code): "HTTP \(code)"
        case .notAFeed: String(localized: "Kein gültiger Feed")
        }
    }
}

public enum FetchOutcome: Sendable {
    case notModified
    case updated(ParsedFeed, etag: String?, lastModified: String?)
}

/// Lädt einen Feed per Conditional GET (ETag / Last-Modified).
public struct FeedFetcher: Sendable {
    let http: any HTTPClient

    public init(http: any HTTPClient) {
        self.http = http
    }

    public func fetch(_ url: URL, etag: String? = nil, lastModified: String? = nil) async throws -> FetchOutcome {
        var request = URLRequest(url: url)
        request.setValue("application/rss+xml, application/atom+xml, application/feed+json, application/json;q=0.9, application/xml;q=0.8, text/xml;q=0.8, */*;q=0.5", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }

        let response = try await http.send(request)
        if response.statusCode == 304 { return .notModified }
        guard (200..<300).contains(response.statusCode) else {
            throw FeedFetchError.httpStatus(response.statusCode)
        }
        do {
            let feed = try FeedParser.parse(response.data, feedURL: response.url)
            return .updated(feed, etag: response.header("ETag"), lastModified: response.header("Last-Modified"))
        } catch {
            throw FeedFetchError.notAFeed
        }
    }
}

/// Reine Funktionen, die den Abrufstatus einer Quelle fortschreiben.
public enum SourceFetchState {
    /// Nach so langer Zeit ohne neue Artikel gilt eine Quelle als „stale“.
    public static let staleAfter: TimeInterval = 30 * 86400
    /// Ab so vielen Fehlschlägen in Folge gilt eine Quelle als fehlerhaft.
    public static let errorAfterFailures = 3

    public static func applySuccess(_ outcome: FetchOutcome, to source: inout Source, now: Date = .now) {
        source.lastFetchedAt = now
        source.consecutiveFailures = 0
        source.failingSince = nil
        source.lastError = nil

        var newest = source.lastNewArticleAt
        if case let .updated(feed, etag, lastModified) = outcome {
            source.etag = etag
            source.lastModified = lastModified
            if source.siteURL == nil { source.siteURL = feed.siteURL }
            let feedNewest = feed.items.compactMap(\.publishedAt).map { min($0, now) }.max()
            newest = [newest, feedNewest].compactMap { $0 }.max()
        }
        let lastActivity = newest ?? source.createdAt
        source.health = now.timeIntervalSince(lastActivity) > staleAfter ? .stale : .healthy
    }

    public static func applyFailure(_ error: any Error, to source: inout Source, now: Date = .now) {
        source.lastFetchedAt = now
        source.consecutiveFailures += 1
        source.failingSince = source.failingSince ?? now
        source.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        source.health = source.consecutiveFailures >= errorAfterFailures ? .error : .warning
    }
}
