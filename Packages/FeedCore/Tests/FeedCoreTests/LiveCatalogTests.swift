import Foundation
import Testing
@testable import FeedCore

/// Prüft alle Katalog-Feeds gegen das echte Netz. Nur bei Bedarf:
/// `LIVE_FEEDS=1 swift test --filter LiveCatalogTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LIVE_FEEDS"] != nil))
struct LiveCatalogTests {
    static let catalogURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appending(path: "../../../../App/Resources/catalog.json")
        .standardized

    static var sources: [Catalog.CatalogSource] {
        let catalog = try! Catalog.load(from: catalogURL)
        let regional = catalog.regions.flatMap(\.sources)
        return catalog.sources(for: Set(catalog.interests.map(\.id))) + regional
    }

    @Test(arguments: sources)
    func catalogFeedParses(source: Catalog.CatalogSource) async throws {
        let outcome = try await FeedFetcher(http: URLSessionHTTPClient()).fetch(source.feedURL)
        guard case let .updated(feed, _, _) = outcome else {
            Issue.record("Keine Daten für \(source.title)")
            return
        }
        #expect(!feed.items.isEmpty, "\(source.title): keine Artikel")
        #expect(feed.items.allSatisfy { !$0.title.isEmpty })
        let dated = feed.items.filter { $0.publishedAt != nil }.count
        #expect(dated * 2 >= feed.items.count, "\(source.title): zu wenige Datumsangaben (\(dated)/\(feed.items.count))")
    }
}
