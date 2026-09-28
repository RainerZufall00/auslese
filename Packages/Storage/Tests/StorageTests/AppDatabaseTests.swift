import Foundation
import Testing
@testable import Storage

struct AppDatabaseTests {
    let db: AppDatabase
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init() throws {
        db = try AppDatabase.inMemory()
    }

    private func makeSource(_ name: String = "heise", role: SourceRole = .interest) async throws -> Source {
        try await db.insertSource(Source(
            feedURL: URL(string: "https://\(name).example/feed")!,
            title: name,
            role: role,
            createdAt: now
        ))
    }

    private func makeArticle(
        _ source: Source,
        guid: String,
        url: String? = nil,
        title: String? = nil,
        excerpt: String? = nil,
        publishedAt: Date? = nil,
        expiresIn: TimeInterval = 3600
    ) -> Article {
        let published = publishedAt ?? now
        return Article(
            sourceID: source.id!,
            guid: guid,
            url: url.flatMap(URL.init(string:)),
            title: title ?? "Artikel \(guid)",
            excerpt: excerpt,
            publishedAt: published,
            fetchedAt: now,
            expiresAt: published.addingTimeInterval(expiresIn)
        )
    }

    @Test func insertSourceIsIdempotentPerFeedURL() async throws {
        let first = try await makeSource()
        let second = try await makeSource()
        #expect(first.id == second.id)
        #expect(try await db.sources().count == 1)
    }

    @Test func duplicatesAreSkippedByGuidAndURL() async throws {
        let source = try await makeSource()
        let other = try await makeSource("golem")
        let inserted = try await db.insertNewArticles([
            makeArticle(source, guid: "a", url: "https://x.example/1"),
            makeArticle(source, guid: "a", url: "https://x.example/2"), // gleiche GUID
            makeArticle(source, guid: "b", url: "https://x.example/1"), // gleiche URL
            makeArticle(source, guid: "c"),
            makeArticle(other, guid: "a", url: "https://x.example/1"), // andere Quelle: erlaubt
        ])
        #expect(inserted.map(\.guid) == ["a", "c", "a"])
        #expect(inserted.allSatisfy { $0.id != nil })

        let again = try await db.insertNewArticles([makeArticle(source, guid: "c")])
        #expect(again.isEmpty)
    }

    @Test func insertingUpdatesLastNewArticleAt() async throws {
        let source = try await makeSource()
        let newest = now.addingTimeInterval(-60)
        try await db.insertNewArticles([
            makeArticle(source, guid: "old", publishedAt: now.addingTimeInterval(-7200)),
            makeArticle(source, guid: "new", publishedAt: newest),
        ])
        #expect(try await db.source(id: source.id!)?.lastNewArticleAt == newest)
    }

    @Test func briefingRoundTrip() async throws {
        let source = try await makeSource()
        let articles = try await db.insertNewArticles([
            makeArticle(source, guid: "1"),
            makeArticle(source, guid: "2"),
            makeArticle(source, guid: "3"),
        ])
        try await db.replaceBriefing(with: [
            BriefingEntry(section: .topStories, position: 0, articleID: articles[2].id!, generatedAt: now),
            BriefingEntry(section: .forYou, position: 1, articleID: articles[0].id!, generatedAt: now),
            BriefingEntry(section: .more, position: 2, articleID: articles[1].id!, generatedAt: now),
        ])
        let briefing = try await db.briefing()
        #expect(briefing.generatedAt == now)
        #expect(briefing.topStories.map(\.article.guid) == ["3"])
        #expect(briefing.forYou.map(\.article.guid) == ["1"])
        #expect(briefing.more.map(\.source.title) == ["heise"])

        try await db.replaceBriefing(with: [])
        #expect(try await db.briefing().isEmpty)
    }

    @Test func briefingCandidatesExcludeExpiredArticles() async throws {
        let source = try await makeSource()
        try await db.insertNewArticles([
            makeArticle(source, guid: "fresh", expiresIn: 3600),
            makeArticle(source, guid: "expired", publishedAt: now.addingTimeInterval(-7200), expiresIn: 3600),
        ])
        let candidates = try await db.briefingCandidates(now: now)
        #expect(candidates.map(\.article.guid) == ["fresh"])
    }

    @Test func impressionsAreLoggedOncePerArticle() async throws {
        let source = try await makeSource()
        let article = try await db.insertNewArticles([makeArticle(source, guid: "1")])[0]
        let pair = (articleID: article.id!, sourceID: source.id!)
        try await db.logImpressions([pair, pair], at: now)
        try await db.logImpressions([pair], at: now)
        try await db.log(Interaction(articleID: article.id!, sourceID: source.id!, type: .open, timestamp: now))

        let stats = try await db.sourceStats(now: now.addingTimeInterval(1))
        #expect(stats.count == 1)
        #expect(stats[0].impressions == 1)
        #expect(stats[0].opens == 1)
        #expect(stats[0].articles == 1)
        #expect(stats[0].previousOpens == 0)
    }

    @Test func sourceStatsSeparateWindows() async throws {
        let source = try await makeSource()
        let article = try await db.insertNewArticles([makeArticle(source, guid: "1")])[0]
        let fortyDaysAgo = now.addingTimeInterval(-40 * 86400)
        try await db.log(Interaction(articleID: article.id!, sourceID: source.id!, type: .open, timestamp: fortyDaysAgo))
        let stats = try await db.sourceStats(now: now)
        #expect(stats[0].opens == 0)
        #expect(stats[0].previousOpens == 1)
    }

    @Test func markReadAndSave() async throws {
        let source = try await makeSource()
        let article = try await db.insertNewArticles([makeArticle(source, guid: "1")])[0]
        try await db.markRead([article.id!], at: now)
        try await db.setSaved(true, articleID: article.id!)
        let item = try #require(try await db.article(id: article.id!))
        #expect(item.article.readAt == now)
        #expect(item.article.isSaved)
    }

    @Test func fullTextSearchMatchesPrefixes() async throws {
        let source = try await makeSource()
        try await db.insertNewArticles([
            makeArticle(source, guid: "1", title: "Nextcloud im Heimnetz betreiben"),
            makeArticle(source, guid: "2", title: "Neues iPhone vorgestellt", excerpt: "Apple zeigt Kameras"),
        ])
        var iterator = db.observeArchive(matching: "heimn").makeAsyncIterator()
        let results = try await iterator.next()
        #expect(results?.map(\.article.guid) == ["1"])

        var byExcerpt = db.observeArchive(matching: "kamera").makeAsyncIterator()
        #expect(try await byExcerpt.next()?.map(\.article.guid) == ["2"])
    }

    @Test func deletingSourceCascades() async throws {
        let source = try await makeSource()
        let article = try await db.insertNewArticles([makeArticle(source, guid: "1")])[0]
        try await db.log(Interaction(articleID: article.id!, sourceID: source.id!, type: .open, timestamp: now))
        try await db.insertHygieneSuggestions([HygieneSuggestion(sourceID: source.id!, kind: .unfollow, createdAt: now)])
        try await db.deleteSource(id: source.id!)
        #expect(try await db.article(id: article.id!) == nil)
        #expect(try await db.sourceStats(now: now).isEmpty)
        #expect(try await db.hygieneKeys(createdSince: .distantPast).isEmpty)
    }

    @Test func hygieneSuggestionsResolve() async throws {
        let source = try await makeSource()
        try await db.insertHygieneSuggestions([HygieneSuggestion(sourceID: source.id!, kind: .unfollow, createdAt: now)])
        var pending = db.observePendingHygieneSuggestions().makeAsyncIterator()
        let items = try #require(try await pending.next())
        #expect(items.map(\.source.title) == ["heise"])

        try await db.resolveHygieneSuggestion(id: items[0].id, as: .dismissed, at: now)
        var after = db.observePendingHygieneSuggestions().makeAsyncIterator()
        #expect(try await after.next()?.isEmpty == true)
        #expect(try await db.hygieneKeys(createdSince: now) == [HygieneKey(sourceID: source.id!, kind: .unfollow)])
    }
}
