import Foundation
import Testing
@testable import Storage

struct ListQueryTests {
    let db: AppDatabase
    let now = Date.now

    init() throws {
        db = try AppDatabase.inMemory()
    }

    private func source(_ name: String, role: SourceRole = .interest, category: String? = nil) async throws -> Source {
        try await db.insertSource(Source(feedURL: URL(string: "https://\(name).example/feed")!, title: name, role: role, createdAt: now, category: category))
    }

    private func article(_ source: Source, guid: String, url: String, sponsored: Bool = false) -> Article {
        Article(
            sourceID: source.id!, guid: guid, url: URL(string: url), title: "Artikel \(guid)",
            content: "<p>Viel HTML</p>", publishedAt: now, fetchedAt: now,
            expiresAt: now.addingTimeInterval(3600), isSponsored: sponsored
        )
    }

    @Test func sameStoryFromTwoFeedsAppearsOnce() async throws {
        let wirtschaft = try await source("wirtschaft")
        let overview = try await source("tagesschau", role: .overview)
        try await db.insertNewArticles([
            article(wirtschaft, guid: "1", url: "https://www.tagesschau.de/wirtschaft/vw-100.html?at_medium=rss"),
            article(overview, guid: "2", url: "https://tagesschau.de/wirtschaft/vw-100.html"),
        ])
        let candidates = try await db.briefingCandidates(now: now)
        #expect(candidates.map(\.source.title) == ["tagesschau"])

        var iterator = db.observeCurrentArticles(now: { [now] in now }).makeAsyncIterator()
        let current = try #require(try await iterator.next())
        #expect(current.count == 1)
        #expect(current.first?.article.content == nil, "Listen laden kein HTML")
    }

    @Test func topicPagesHideAds() async throws {
        let golem = try await source("golem", category: "tech")
        try await db.insertNewArticles([
            article(golem, guid: "1", url: "https://golem.example/a"),
            article(golem, guid: "2", url: "https://golem.example/anzeige", sponsored: true),
        ])
        var iterator = db.observeArticles(category: "tech").makeAsyncIterator()
        let items = try #require(try await iterator.next())
        #expect(items.map(\.article.guid) == ["1"])
    }
}
