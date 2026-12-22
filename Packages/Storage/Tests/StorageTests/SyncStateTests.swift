import Foundation
import Testing
@testable import Storage

struct SyncStateTests {
    let db: AppDatabase
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let feedURL = URL(string: "https://heise.example/feed")!

    init() throws {
        db = try AppDatabase.inMemory()
    }

    private func makeSource() async throws -> Source {
        try await db.insertSource(Source(feedURL: feedURL, title: "heise", createdAt: now))
    }

    private func article(_ source: Source, guid: String = "a", url: String? = "https://heise.example/a") -> Article {
        Article(
            sourceID: source.id!,
            guid: guid,
            url: url.flatMap(URL.init(string:)),
            title: "Artikel",
            publishedAt: now,
            fetchedAt: now,
            expiresAt: now.addingTimeInterval(3600)
        )
    }

    private func remote(isSaved: Bool = false, savedChangedAt: Date? = nil, readAt: Date? = nil, url: String? = "https://heise.example/a") -> ArticleSyncState {
        ArticleSyncState(
            url: url.flatMap(URL.init(string:)),
            guid: "a",
            feedURL: feedURL,
            title: "Artikel",
            sourceTitle: "heise",
            publishedAt: now,
            isSaved: isSaved,
            savedChangedAt: savedChangedAt,
            readAt: readAt
        )
    }

    @Test func mergeKeepsNewerSaveAndEarliestRead() {
        let a = remote(isSaved: true, savedChangedAt: now, readAt: now.addingTimeInterval(60))
        let b = remote(isSaved: false, savedChangedAt: now.addingTimeInterval(10), readAt: now)
        let merged = a.merged(with: b)
        #expect(merged.isSaved == false)
        #expect(merged.readAt == now)
        #expect(b.merged(with: a).isSaved == false)
    }

    @Test func keyIsStableAcrossDevices() {
        let url = URL(string: "https://heise.example/a")!
        #expect(ArticleSyncState.key(url: url, guid: "x") == ArticleSyncState.key(url: url, guid: "y"))
        #expect(ArticleSyncState.key(url: nil, guid: "x") != ArticleSyncState.key(url: nil, guid: "y"))
    }

    @Test func remoteStateAppliesToKnownArticle() async throws {
        let source = try await makeSource()
        let inserted = try await db.insertNewArticles([article(source)])
        let needsUpload = try await db.applyRemoteSyncState(remote(isSaved: true, savedChangedAt: now, readAt: now))
        #expect(!needsUpload)
        let stored = try #require(try await db.article(id: inserted[0].id!))
        #expect(stored.article.isSaved)
        #expect(stored.article.readAt == now)
    }

    @Test func remoteSavedArticleIsCreatedUnderSameSource() async throws {
        _ = try await makeSource()
        try await db.applyRemoteSyncState(remote(isSaved: true, savedChangedAt: now), now: now)
        var iterator = db.observeSavedArticles().makeAsyncIterator()
        let saved = try #require(try await iterator.next())
        #expect(saved.map(\.article.title) == ["Artikel"])
        #expect(saved.first?.article.expiresAt == now)
    }

    @Test func articleFetchedLaterPicksUpRemoteState() async throws {
        let source = try await makeSource()
        try await db.applyRemoteSyncState(remote(readAt: now))
        let inserted = try await db.insertNewArticles([article(source)])
        #expect(inserted[0].readAt == now)
    }

    @Test func localReadDoesNotOverrideRemoteSave() async throws {
        let source = try await makeSource()
        let inserted = try await db.insertNewArticles([article(source)])
        let id = inserted[0].id!
        try await db.applyRemoteSyncState(remote(isSaved: true, savedChangedAt: now))
        try await db.markRead([id], at: now)
        let keys = try await db.captureSyncStates(articleIDs: [id])
        let state = try #require(try await db.syncState(key: keys[0]))
        #expect(state.isSaved)
        #expect(state.savedChangedAt == now)
        #expect(state.readAt == now)
    }

    @Test func olderLocalChangeIsReportedForUpload() async throws {
        let source = try await makeSource()
        let inserted = try await db.insertNewArticles([article(source)])
        try await db.setSaved(true, articleID: inserted[0].id!)
        try await db.captureSyncStates(articleIDs: [inserted[0].id!], savedChangedAt: now.addingTimeInterval(60))
        let needsUpload = try await db.applyRemoteSyncState(remote(isSaved: false, savedChangedAt: now))
        #expect(needsUpload)
        let stored = try #require(try await db.article(id: inserted[0].id!))
        #expect(stored.article.isSaved)
    }

    @Test func savedBeforeSyncingWinsOverADeviceThatOnlyReadIt() async throws {
        // iPhone: nur gelesen, Abgleich zuerst eingeschaltet. iPad: schon vorher gemerkt.
        let source = try await makeSource()
        let id = try await db.insertNewArticles([article(source)])[0].id!
        try await db.setSaved(true, articleID: id)
        _ = try await db.captureAllSyncStates(readSince: now)
        let needsUpload = try await db.applyRemoteSyncState(remote(readAt: now))
        #expect(needsUpload)
        let stored = try #require(try await db.article(id: id)).article
        #expect(stored.isSaved)
        #expect(stored.readAt == now)
    }

    @Test func savedWhileSyncWasOffSurvivesTurningItOn() async throws {
        let source = try await makeSource()
        let id = try await db.insertNewArticles([article(source)])[0].id!
        try await db.markRead([id], at: now)
        try await db.captureSyncStates(articleIDs: [id])
        // Abgleich aus, gemerkt (frühere Versionen hielten das nicht fest), Abgleich wieder an.
        try await db.setSaved(true, articleID: id)
        _ = try await db.captureAllSyncStates(readSince: now)
        try await db.applyRemoteSyncState(remote(readAt: now))
        #expect(try await db.article(id: id)?.article.isSaved == true)
    }

    @Test func unsavedElsewhereStillWinsAfterTurningSyncOffAndOn() async throws {
        let source = try await makeSource()
        let id = try await db.insertNewArticles([article(source)])[0].id!
        try await db.setSaved(true, articleID: id)
        try await db.captureSyncStates(articleIDs: [id], savedChangedAt: now)
        _ = try await db.captureAllSyncStates(readSince: now)
        try await db.applyRemoteSyncState(remote(isSaved: false, savedChangedAt: now.addingTimeInterval(60)))
        #expect(try await db.article(id: id)?.article.isSaved == false)
    }

    @Test func aReadStateNeverRemovesASaveThatWasNotCaptured() async throws {
        let source = try await makeSource()
        let id = try await db.insertNewArticles([article(source)])[0].id!
        try await db.setSaved(true, articleID: id)
        let needsUpload = try await db.applyRemoteSyncState(remote(readAt: now))
        #expect(needsUpload)
        #expect(try await db.article(id: id)?.article.isSaved == true)
    }

    @Test func mergeWithoutTimestampsKeepsTheSaveInBothDirections() {
        let saved = remote(isSaved: true), read = remote(readAt: now)
        #expect(saved.merged(with: read).isSaved)
        #expect(read.merged(with: saved).isSaved)
    }

    @Test func pruneRemovesOldReadStatesOnly() async throws {
        _ = try await makeSource()
        try await db.applyRemoteSyncState(remote(readAt: now.addingTimeInterval(-100 * 86400)))
        try await db.applyRemoteSyncState(remote(isSaved: true, savedChangedAt: now, url: "https://heise.example/b"))
        let pruned = try await db.pruneSyncStates(readBefore: now.addingTimeInterval(-60 * 86400))
        #expect(pruned.count == 1)
    }

    @Test func recentlyUnsavedStatesStayUntilEveryDeviceHadTheChance() async throws {
        _ = try await makeSource()
        try await db.applyRemoteSyncState(remote(isSaved: false, savedChangedAt: now))
        try await db.applyRemoteSyncState(remote(isSaved: false, savedChangedAt: now.addingTimeInterval(-100 * 86400), url: "https://heise.example/b"))
        let pruned = try await db.pruneSyncStates(readBefore: now.addingTimeInterval(-60 * 86400))
        #expect(pruned == [ArticleSyncState.key(url: URL(string: "https://heise.example/b"), guid: "a")])
    }
}
