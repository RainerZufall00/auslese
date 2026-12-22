import Foundation
import Storage
import Testing
@testable import FeedCore

struct LocalProviderTests {
    let db: AppDatabase
    let http: MockHTTPClient
    let provider: LocalProvider

    init() throws {
        db = try AppDatabase.inMemory()
        http = MockHTTPClient([
            "https://news.example/feed": .init(body: Fixtures.rss, etag: "\"v1\""),
            "https://blog.example/feed.atom": .init(body: Fixtures.atom),
        ])
        provider = LocalProvider(database: db, http: http)
    }

    @Test func refreshFetchesAllSourcesAndUsesConditionalGET() async throws {
        let news = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .overview)
        _ = try await provider.subscribe(to: URL(string: "https://blog.example/feed.atom")!, title: nil, role: .interest)

        let first = try await provider.collect()
        #expect(first.count == 3)
        #expect(Set(first.map(\.sourceID)).count == 2)

        let stored = try #require(try await db.source(id: news.id!))
        #expect(stored.etag == "\"v1\"")
        #expect(stored.consecutiveFailures == 0)
        #expect(stored.lastFetchedAt != nil)

        // Zweiter Abruf: ETag wird mitgeschickt, der Server antwortet 304.
        let second = try await provider.collect()
        #expect(second.allSatisfy { $0.sourceID != news.id })
        let conditional = http.requests.filter { $0.url?.absoluteString == "https://news.example/feed" }.last
        #expect(conditional?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
    }

    @Test func failedStoreKeepsTheOldETag() async throws {
        let news = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .overview)
        await #expect(throws: StoreFailure.self) {
            try await provider.refresh { _ in throw StoreFailure() }
        }
        let stored = try #require(try await db.source(id: news.id!))
        #expect(stored.etag == nil, "Sonst antwortet der Server beim nächsten Mal 304 und die Artikel fehlen")

        let retried = try await provider.collect()
        #expect(retried.count == 2)
    }

    @Test func subscribeWithoutTitleReadsItFromTheFeed() async throws {
        let source = try await provider.subscribe(to: URL(string: "https://blog.example/feed.atom")!, title: nil, role: .interest)
        #expect(source.title == "Beispiel Blog")
        #expect(source.siteURL == URL(string: "https://blog.example/"))
    }

    @Test func failuresAreRecordedPerSource() async throws {
        let broken = try await provider.subscribe(to: URL(string: "https://gone.example/feed")!, title: "Weg", role: .interest)
        for _ in 0..<3 { _ = try await provider.collect() }
        let stored = try #require(try await db.source(id: broken.id!))
        #expect(stored.consecutiveFailures == 3)
        #expect(stored.health == .error)
        #expect(stored.lastError == "HTTP 404")
        #expect(stored.failingSince != nil)
    }

    @Test func withoutConnectionNothingIsBlamedOnTheSources() async throws {
        let news = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .interest)
        _ = try await provider.subscribe(to: URL(string: "https://blog.example/feed.atom")!, title: "Blog", role: .interest)
        http.fail("https://news.example/feed", with: .notConnectedToInternet)
        http.fail("https://blog.example/feed.atom", with: .dataNotAllowed)

        await #expect(throws: URLError.self) { _ = try await provider.collect() }
        let stored = try #require(try await db.source(id: news.id!))
        #expect(stored.consecutiveFailures == 0)
        #expect(stored.health == .healthy)
        #expect(stored.lastFetchedAt == nil)
    }

    @Test func losingTheConnectionHalfwayKeepsWhatArrived() async throws {
        let news = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .interest)
        _ = try await provider.subscribe(to: URL(string: "https://blog.example/feed.atom")!, title: "Blog", role: .interest)
        http.fail("https://news.example/feed", with: .notConnectedToInternet)

        #expect(try await provider.collect().count == 1)
        #expect(try await db.source(id: news.id!)?.consecutiveFailures == 0)
    }

    @Test func aServerThatCannotBeReachedStillCountsAsAFailure() async throws {
        let news = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .interest)
        http.fail("https://news.example/feed", with: .timedOut)
        _ = try await provider.collect()
        #expect(try await db.source(id: news.id!)?.consecutiveFailures == 1)
    }

    @Test func aCancelledRefreshIsNotAFailure() async throws {
        let news = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .interest)
        http.fail("https://news.example/feed", with: .cancelled)
        await #expect(throws: CancellationError.self) { _ = try await provider.collect() }
        #expect(try await db.source(id: news.id!)?.consecutiveFailures == 0)
    }

    @Test func refreshKeepsUserChangesMadeMeanwhile() async throws {
        var source = try await provider.subscribe(to: URL(string: "https://news.example/feed")!, title: "News", role: .interest)
        source.role = .overview
        source.title = "Umbenannt"
        try await db.updateSource(source)
        _ = try await provider.collect()
        let stored = try #require(try await db.source(id: source.id!))
        #expect(stored.role == .overview)
        #expect(stored.title == "Umbenannt")
    }
}

struct SourceFetchStateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func successResetsFailuresAndDetectsStaleFeeds() {
        var source = Source(
            feedURL: URL(string: "https://x.example")!,
            title: "X",
            lastNewArticleAt: now.addingTimeInterval(-40 * 86400),
            health: .error,
            consecutiveFailures: 5,
            failingSince: now,
            createdAt: now.addingTimeInterval(-100 * 86400)
        )
        SourceFetchState.applySuccess(.notModified, to: &source, now: now)
        #expect(source.consecutiveFailures == 0)
        #expect(source.failingSince == nil)
        #expect(source.health == .stale)
    }

    @Test func failuresEscalateToError() {
        var source = Source(feedURL: URL(string: "https://x.example")!, title: "X", createdAt: now)
        SourceFetchState.applyFailure(FeedFetchError.notAFeed, to: &source, now: now)
        #expect(source.health == .warning)
        #expect(source.failingSince == now)
        SourceFetchState.applyFailure(FeedFetchError.notAFeed, to: &source, now: now.addingTimeInterval(60))
        SourceFetchState.applyFailure(FeedFetchError.notAFeed, to: &source, now: now.addingTimeInterval(120))
        #expect(source.health == .error)
        #expect(source.failingSince == now)
        #expect(source.lastError == "Kein gültiger Feed")
    }
}

private struct StoreFailure: Error {}

private actor Collector {
    var articles: [FetchedArticle] = []
    func add(_ new: [FetchedArticle]) { articles += new }
}

extension FeedProvider {
    /// Sammelt alle Artikel eines Abrufs ein, statt sie zu speichern.
    func collect() async throws -> [FetchedArticle] {
        let collector = Collector()
        try await refresh { await collector.add($0) }
        return await collector.articles
    }
}
