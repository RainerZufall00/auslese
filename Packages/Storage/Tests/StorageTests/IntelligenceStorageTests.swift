import Foundation
import Testing
@testable import Storage

struct IntelligenceStorageTests {
    let db: AppDatabase
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        db = try AppDatabase.inMemory()
    }

    private func setUp(articles count: Int, sources: Int = 1) async throws -> [Article] {
        var result: [Article] = []
        for s in 0..<sources {
            let source = try await db.insertSource(Source(feedURL: URL(string: "https://s\(s).example/feed")!, title: "S\(s)", createdAt: now))
            let articles = (0..<count).map { i in
                Article(sourceID: source.id!, guid: "\(s)-\(i)", title: "Titel \(i)", excerpt: "Text \(i)",
                        publishedAt: now.addingTimeInterval(-Double(i) * 60), fetchedAt: now, expiresAt: now.addingTimeInterval(3600))
            }
            result += try await db.insertNewArticles(articles)
        }
        return result
    }

    @Test func embeddingsRoundTrip() async throws {
        let articles = try await setUp(articles: 3)
        let pending = try await db.articlesNeedingEmbedding(since: now.addingTimeInterval(-86400), now: now, limit: 10)
        #expect(pending.count == 3)
        #expect(pending.first?.text == "Titel 0. Text 0")

        try await db.saveEmbeddings([articles[0].id!: [0.5, -1, 2]])
        let embedded = try await db.embeddedArticles(since: .distantPast)
        #expect(embedded.map(\.vector) == [[0.5, -1, 2]])
        #expect(try await db.articlesNeedingEmbedding(since: now.addingTimeInterval(-86400), now: now, limit: 10).count == 2)
    }

    @Test func oldArticlesWithReadingSignalsAreEmbeddedToo() async throws {
        let source = try await db.insertSource(Source(feedURL: URL(string: "https://old.example")!, title: "Alt", createdAt: now))
        let old = try await db.insertNewArticles([Article(sourceID: source.id!, guid: "x", title: "Alt",
            publishedAt: now.addingTimeInterval(-30 * 86400), expiresAt: now.addingTimeInterval(-29 * 86400))])[0]
        #expect(try await db.articlesNeedingEmbedding(since: now.addingTimeInterval(-86400), now: now, limit: 10).isEmpty)
        try await db.log(Interaction(articleID: old.id!, sourceID: source.id!, type: .open, timestamp: now))
        #expect(try await db.articlesNeedingEmbedding(since: now.addingTimeInterval(-86400), now: now, limit: 10).count == 1)
    }

    @Test func articlesWithReadingSignalsAreEmbeddedFirst() async throws {
        let articles = try await setUp(articles: 3)
        try await db.log(Interaction(articleID: articles[2].id!, sourceID: articles[2].sourceID, type: .moreLikeThis, timestamp: now))
        let pending = try await db.articlesNeedingEmbedding(since: now.addingTimeInterval(-86400), now: now, limit: 1)
        #expect(pending.map(\.articleID) == [articles[2].id])
    }

    @Test func deletingASourceUpdatesItsStories() async throws {
        let articles = try await setUp(articles: 1, sources: 3) // je ein Artikel von S0, S1, S2
        try await db.applyClusters(joins: [:], newClusters: [articles.map { $0.id! }], now: now)
        let clusterID = try #require(try await db.article(id: articles[0].id!)?.article.clusterID)
        #expect(try await db.clusterSourceCounts([clusterID]) == [clusterID: 3])

        try await db.deleteSource(id: articles[0].sourceID)
        #expect(try await db.clusterSourceCounts([clusterID]) == [clusterID: 2])
        try await db.deleteSource(id: articles[1].sourceID)
        try await db.deleteSource(id: articles[2].sourceID)
        #expect(try await db.clusterSourceCounts([clusterID]).isEmpty)
    }

    @Test func trimDropsOnlyWhatCanBeRecomputed() async throws {
        let source = try await db.insertSource(Source(feedURL: URL(string: "https://old.example")!, title: "Alt", createdAt: now))
        let old = now.addingTimeInterval(-200 * 86400)
        func article(_ guid: String, saved: Bool = false) -> Article {
            Article(sourceID: source.id!, guid: guid, title: guid, publishedAt: old, fetchedAt: old, expiresAt: old, isSaved: saved)
        }
        let articles = try await db.insertNewArticles([article("plain"), article("read"), article("saved", saved: true)])
        let ids = articles.map { $0.id! }
        try await db.saveEmbeddings(Dictionary(uniqueKeysWithValues: ids.map { ($0, [1, 0]) }))
        try await db.saveFullTexts(ids.map { FullTextResult(articleID: $0, content: "<p>Volltext</p>", isAccessibleForFree: nil) }, at: old)
        try await db.log(Interaction(articleID: ids[1], sourceID: source.id!, type: .open, timestamp: old))
        try await db.logImpressions([(ids[0], source.id!)], at: old)

        try await db.trim(now: now)

        let embedded = try await db.embeddedArticles(since: .distantPast).map(\.id)
        #expect(embedded == [ids[1]], "Mit Lese-Signal bleibt das Embedding fürs Profil")
        let stillFull = try await db.recentArticles(minWordCount: .max, limit: 10).map(\.article.id)
        #expect(stillFull == [ids[2]], "Nur Gemerktes behält den Volltext")
        #expect(try await db.sourceStats(now: old.addingTimeInterval(1)).first?.impressions == 0)
    }

    @Test func clustersCountDistinctSources() async throws {
        let articles = try await setUp(articles: 2, sources: 2) // S0: 0,1 · S1: 2,3
        try await db.applyClusters(joins: [:], newClusters: [[articles[0].id!, articles[1].id!, articles[2].id!]], now: now)
        let clusterID = try #require(try await db.article(id: articles[0].id!)?.article.clusterID)
        #expect(try await db.clusterSourceCounts([clusterID]) == [clusterID: 2])

        let siblings = try await db.clusterSiblings(of: articles[0].id!)
        #expect(siblings.map(\.article.id) == [articles[1].id, articles[2].id]) // älteste zuerst

        try await db.applyClusters(joins: [articles[3].id!: clusterID], newClusters: [], now: now)
        #expect(try await db.article(id: articles[3].id!)?.article.clusterID == clusterID)
        #expect(try await db.clusterSourceCounts([clusterID]) == [clusterID: 2])
    }

    @Test func profileAndSeedsPersist() async throws {
        #expect(try await db.interestProfile() == nil)
        try await db.saveInterestProfile(InterestProfile(vector: [1, 2], lastInteractionID: 5, updatedAt: now))
        try await db.saveInterestProfile(InterestProfile(vector: [3, 4], lastInteractionID: 7, updatedAt: now))
        #expect(try await db.interestProfile() == InterestProfile(vector: [3, 4], lastInteractionID: 7, updatedAt: now))

        try await db.replaceInterestSeeds([InterestSeed(id: "tech", title: "Tech", vector: [1, 0])])
        #expect(try await db.interestSeeds().map(\.title) == ["Tech"])
    }

    @Test func profileInteractionsWaitForEmbeddings() async throws {
        let articles = try await setUp(articles: 2)
        let sourceID = articles[0].sourceID
        try await db.saveEmbeddings([articles[0].id!: [1, 0]])
        let first = try await db.log(Interaction(articleID: articles[0].id!, sourceID: sourceID, type: .open, timestamp: now))
        try await db.log(Interaction(articleID: articles[0].id!, sourceID: sourceID, type: .impression, timestamp: now))
        try await db.log(Interaction(articleID: articles[1].id!, sourceID: sourceID, type: .open, timestamp: now))

        let result = try await db.profileInteractions(after: 0, types: [.open, .readComplete])
        #expect(result.items.map(\.interaction.id) == [first.id])
        #expect(result.items.first?.vector == [1, 0])
        #expect(result.pendingFrom != nil)
    }

    @Test func briefingEntriesKeepReasons() async throws {
        let articles = try await setUp(articles: 1)
        try await db.replaceBriefing(with: [BriefingEntry(section: .forYou, position: 0, articleID: articles[0].id!,
            generatedAt: now, reasonKind: "matchesInterest", reasonValue: "Tech", clusterSize: 3)])
        let item = try #require(try await db.briefing().forYou.first)
        #expect(item.briefingEntry.reasonValue == "Tech")
        #expect(item.briefingEntry.clusterSize == 3)
    }

    @Test func recurringShortTitlesAreNotArticles() async throws {
        let source = try await db.insertSource(Source(feedURL: URL(string: "https://ts.example/feed")!, title: "tagesschau", createdAt: now))
        func show(_ guid: String, _ title: String, words: Int = 6) -> Article {
            Article(sourceID: source.id!, guid: guid, title: title, wordCount: words, publishedAt: now, fetchedAt: now,
                    expiresAt: now.addingTimeInterval(3600))
        }
        try await db.insertNewArticles([show("a", "tagesschau in 100 Sekunden"), show("n", "Spahn tritt zurück")])
        try await db.insertNewArticles([show("b", "Tagesschau in 100 Sekunden"), show("m", "Spahn tritt zurück", words: 400)])

        let candidates = try await db.briefingCandidates(now: now)
        #expect(candidates.map(\.article.guid).sorted() == ["m", "n"]) // Sendungen fallen raus, beide Male
        #expect(try await db.saveSummary(articleID: candidates[0].id, summary: "Kurz.", at: now) == ())
        #expect(try await db.article(id: candidates[0].id)?.article.summary == "Kurz.")
    }
}
