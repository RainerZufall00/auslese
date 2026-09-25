import Foundation
import Testing
@testable import FeedCore

/// Lesemodus gegen echte Artikelseiten. Nur bei Bedarf:
/// `LIVE_FEEDS=1 swift test --filter LiveExtractionTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_FEEDS"] != nil))
struct LiveExtractionTests {
    @Test(arguments: [
        "https://www.tagesschau.de/index~rss2.xml",
        "https://www.spiegel.de/schlagzeilen/index.rss",
        "https://newsfeed.zeit.de/index",
        "https://rss.sueddeutsche.de/rss/Topthemen",
        "https://www.heise.de/rss/heise-atom.xml",
        "https://rss.golem.de/rss.php?feed=RSS2.0",
        "https://www.swr.de/~rss/swraktuell/baden-wuerttemberg/stuttgart/index.xml",
        "https://www.theverge.com/rss/index.xml",
        "https://www.deutschlandfunk.de/nachrichten-100.rss",
        "https://www.nzz.ch/recent.rss",
    ])
    func extractsRecentArticles(feed: String) async throws {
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
                print(String(format: "%5.2fs %14@ (Feed: %4d) %-7@ %@", Date().timeIntervalSince(start), words, item.wordCount, paywall, String(item.title.prefix(60))))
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
}
