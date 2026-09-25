import Foundation
import Testing
@testable import Storage

struct ContentFlagsStorageTests {
    let db: AppDatabase
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        db = try AppDatabase.inMemory()
    }

    private func insert(_ guid: String, sponsored: Bool = false, wordCount: Int = 20) async throws -> Article {
        let source = try await db.insertSource(Source(feedURL: URL(string: "https://s.example/feed")!, title: "S", createdAt: now))
        return try await db.insertNewArticles([Article(
            sourceID: source.id!, guid: guid, url: URL(string: "https://s.example/\(guid)"), title: guid,
            wordCount: wordCount, publishedAt: now, fetchedAt: now, expiresAt: now.addingTimeInterval(3600),
            isSponsored: sponsored
        )])[0]
    }

    @Test func sponsoredArticlesNeverReachTheBriefing() async throws {
        _ = try await insert("anzeige", sponsored: true)
        _ = try await insert("meldung")
        #expect(try await db.briefingCandidates(now: now).map(\.article.guid) == ["meldung"])
    }

    @Test func fullTextIsFetchedOnceAndCanRevealPaywalls() async throws {
        let short = try await insert("kurz", wordCount: 20)
        let long = try await insert("lang", wordCount: 800)
        #expect(try await db.articlesNeedingFullText(among: [short.id!, long.id!], maxWordCount: 150).map(\.guid) == ["kurz"])

        try await db.saveFullText(articleID: short.id!, content: "<p>Volltext</p>", isAccessibleForFree: false, at: now)
        let stored = try #require(try await db.article(id: short.id!)?.article)
        #expect(stored.readableContent == "<p>Volltext</p>")
        #expect(stored.isPaywalled)
        #expect(try await db.articlesNeedingFullText(among: [short.id!], maxWordCount: 150).isEmpty)
    }

    @Test func failedAttemptsAreNotRetried() async throws {
        let article = try await insert("fehler")
        try await db.saveFullText(articleID: article.id!, content: nil, isAccessibleForFree: nil, at: now)
        #expect(try await db.articlesNeedingFullText(among: [article.id!], maxWordCount: 150).isEmpty)
        #expect(try await db.article(id: article.id!)?.article.isPaywalled == false)
    }

    @Test func subscriptionIsAUserSetting() async throws {
        var source = try await db.insertSource(Source(feedURL: URL(string: "https://abo.example")!, title: "Abo", createdAt: now))
        source.hasSubscription = true
        try await db.updateSettings(of: source)
        #expect(try await db.source(id: source.id!)?.hasSubscription == true)
    }
}
