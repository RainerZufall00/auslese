import Foundation
import Testing
@testable import FeedCore

/// Lesemodus gegen echte Artikelseiten. Nur bei Bedarf:
/// `LIVE_FEEDS=1 swift test --filter LiveExtractionTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_FEEDS"] != nil))
struct LiveExtractionTests {
    /// Eigene Liste: `LIVE_FEEDS=urls.txt` (eine Feed-URL pro Zeile).
    static var feeds: [String] {
        if let path = ProcessInfo.processInfo.environment["LIVE_FEEDS"],
           let text = try? String(contentsOfFile: path, encoding: .utf8) {
            return text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        }
        return defaultFeeds
    }

    @Test(arguments: feeds)
    func extractsRecentArticles(feed: String) async throws {
        try await check(feed)
    }

    static let defaultFeeds = [
        "https://www.tagesschau.de/index~rss2.xml",
        "https://www.spiegel.de/index.rss",
        "https://newsfeed.zeit.de/index",
        "https://rss.sueddeutsche.de/rss/Topthemen",
        "https://www.heise.de/rss/heise-atom.xml",
        "https://rss.golem.de/rss.php?feed=RSS2.0",
        "https://www.swr.de/~rss/swraktuell/baden-wuerttemberg/stuttgart/index.xml",
        "https://www.theverge.com/rss/index.xml",
        "https://www.deutschlandfunk.de/nachrichten-100.rss",
        "https://www.nzz.ch/startseite.rss",
    ]

    private func check(_ feed: String) async throws {
        let http = URLSessionHTTPClient()
        guard case let .updated(parsed, _, _) = try await FeedFetcher(http: http).fetch(URL(string: feed)!) else { return }
        let extractor = ArticleExtractor(http: http)
        var readable = 0
        // Videoseiten haben keinen Text – die zählen hier nicht.
        for item in parsed.items.filter({ !($0.url?.path().contains("video") ?? false) }).prefix(5) {
            guard let url = item.url else { continue }
            let start = Date()
            do {
                let article = try await extractor.extract(from: url, feedText: item.title + " " + (item.excerpt ?? ""))
                // Lesbar oder zumindest mit Paywall-Auskunft – beides ist ein brauchbares Ergebnis.
                if article.contentHTML != nil || article.isAccessibleForFree == false { readable += 1 }
                let paywall = article.isAccessibleForFree.map { $0 ? "frei" : "PAYWALL" } ?? "?"
                let words = article.contentHTML == nil ? "nicht lesbar" : "\(article.wordCount) Wörter"
                print(String(format: "%5.2fs %14@ (Feed: %4d) %-7@ %@ | %@", Date().timeIntervalSince(start), words, item.wordCount, paywall, String(item.title.prefix(50)), url.host() ?? ""))
                if article.contentHTML == nil {
                    print("    " + (await diagnose(url, feedText: item.title + " " + (item.excerpt ?? ""), http: http)))
                }
            } catch ArticleExtractionError.consentRequired {
                // Golem & Co.: bewusst keine automatische Einwilligung – gilt als korrekt behandelt.
                readable += 1
                print("  EINWILLIGUNG: \(item.title.prefix(60))")
            } catch {
                print("  FEHLER \(error): \(item.title.prefix(60)) \(url)")
            }
        }
        #expect(readable >= 2, "\(feed): zu wenige Artikel lesbar")
    }

    /// Welche Prüfung des Lesemodus eine Seite verwirft – zum Nachbessern.
    private func diagnose(_ url: URL, feedText: String, http: some HTTPClient) async -> String {
        do {
            var request = URLRequest(url: url)
            request.setValue(ArticleExtractor.userAgent, forHTTPHeaderField: "User-Agent")
            let response = try await http.send(request)
            let html = String(decoding: response.data, as: UTF8.self)
            let normalized = try ArticleExtractor.normalize(html, url: response.url)
            guard let content = try Readability.parse(html: normalized, url: response.url) else {
                return "Readability findet keinen Artikel (HTML \(html.count / 1024) KB, normalisiert \(normalized.count / 1024) KB)"
            }
            let text = HTMLText.plainText(from: content)
            let words = HTMLText.wordCount(of: text)
            let density = try ArticleExtractor.linkDensity(of: content)
            let matches = ArticleExtractor.matchesFeedText(text, feedText: feedText)
            let paywall = PaywallDetector.isAccessibleForFree(html: html).map { $0 ? "frei" : "Paywall" } ?? "?"
            return "Wörter \(words), Linkdichte \(String(format: "%.2f", density)), passt zum Feed \(matches), \(paywall) | \(text.prefix(200))"
        } catch {
            return "Diagnose gescheitert: \(error)"
        }
    }
}
