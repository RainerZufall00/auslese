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

    @Test func feedsOfOneHouseShareAPublisher() {
        func publisher(_ feed: String, site: String? = nil) -> String {
            Source(feedURL: URL(string: feed)!, siteURL: site.flatMap(URL.init(string:)), title: "S").publisher
        }
        #expect(publisher("https://www.tagesschau.de/index~rss2.xml") == "tagesschau.de")
        #expect(publisher("https://rss.dw.com/rdf/rss-de-all") == publisher("https://rss.dw.com/rdf/rss-en-all"))
        #expect(publisher("https://feeds.bbci.co.uk/news/rss.xml", site: "https://www.bbc.co.uk/news") == "bbc.co.uk")
        #expect(publisher("https://feeds.feedburner.com/x", site: "https://www.heise.de/") == "heise.de")
    }

    @Test func knownArticlesAreNotCheckedAgain() async throws {
        let stored = try await insert("alt")
        let fresh = Article(sourceID: stored.sourceID, guid: "neu", title: "Neu", publishedAt: now, expiresAt: now)
        var sameURL = fresh
        sameURL.guid = "andere-guid"
        sameURL.url = stored.url
        #expect(try await db.unknownArticles([fresh, sameURL, stored]).map(\.guid) == ["neu"])
    }

    @Test func paywallHistoryCountsOnlyCheckedArticles() async throws {
        let locked = try await insert("gesperrt")
        let free = try await insert("frei")
        _ = try await insert("ungeprüft")
        try await db.savePaywallChecks([locked.id!: false, free.id!: nil], at: now)
        let history = try await db.paywallHistory(sourceID: locked.sourceID, since: now.addingTimeInterval(-60))
        #expect(history.checked == 2)
        #expect(history.locked == 1)
        #expect(try await db.article(id: locked.id!)?.article.isPaywalled == true)
        #expect(try await db.article(id: free.id!)?.article.isPaywalled == false)
    }

    @Test func recheckCoversUncheckedCurrentTeasersWithoutSubscriptions() async throws {
        let checked = try await insert("geprüft")
        let open = try await insert("offen")
        _ = try await insert("lang", wordCount: 800)
        try await db.savePaywallChecks([checked.id!: true], at: now)
        var abo = try await db.insertSource(Source(feedURL: URL(string: "https://abo.example/feed")!, title: "Abo", createdAt: now))
        abo.hasSubscription = true
        try await db.updateSource(abo)
        _ = try await db.insertNewArticles([Article(
            sourceID: abo.id!, guid: "abo", url: URL(string: "https://abo.example/1"), title: "Abo",
            wordCount: 20, publishedAt: now, fetchedAt: now, expiresAt: now.addingTimeInterval(3600)
        )])
        #expect(try await db.articlesNeedingPaywallCheck(maxWordCount: 150, now: now).map(\.guid) == [open.guid])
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
