import CloudKit
import Foundation
import Storage
import Testing
@testable import CloudBackup

struct ReadingSyncTests {
    @Test func recordRoundTrip() throws {
        let state = ArticleSyncState(
            url: URL(string: "https://heise.example/a"),
            guid: "a",
            feedURL: URL(string: "https://heise.example/feed")!,
            title: "Artikel",
            sourceTitle: "heise",
            publishedAt: Date(timeIntervalSince1970: 1_800_000_000),
            isSaved: true,
            savedChangedAt: Date(timeIntervalSince1970: 1_800_000_100),
            readAt: nil
        )
        let record = ReadingSync.record(for: state)
        #expect(record.recordID.recordName == state.key)
        #expect(record.recordID.zoneID.zoneName == "Lesestand")
        let decoded = try #require(ReadingSync.state(from: record))
        #expect(decoded.hasSameState(as: state))
        #expect(decoded.url == state.url)
        #expect(decoded.title == "Artikel")
        #expect(decoded.systemFields != nil)
    }

    @Test func savingWhileSyncIsNotRunningIsRecorded() async throws {
        let database = try AppDatabase.inMemory()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let source = try await database.insertSource(Source(feedURL: URL(string: "https://heise.example/feed")!, title: "heise", createdAt: now))
        let id = try #require(try await database.insertNewArticles([Article(
            sourceID: source.id!, guid: "a", url: URL(string: "https://heise.example/a"), title: "Artikel",
            publishedAt: now, fetchedAt: now, expiresAt: now
        )]).first?.id)
        let stateURL = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        try Data("{}".utf8).write(to: stateURL)
        let sync = ReadingSync(containerIdentifier: "iCloud.test", database: database, stateURL: stateURL, onEvent: { _ in })

        try await database.setSaved(true, articleID: id)
        await sync.articlesChanged([id], savedChanged: true)

        let state = try await database.syncState(key: ArticleSyncState.key(url: URL(string: "https://heise.example/a"), guid: "a"))
        #expect(state?.isSaved == true)
        #expect(state?.savedChangedAt != nil)
        #expect(!FileManager.default.fileExists(atPath: stateURL.path()), "der nächste Start gleicht alles neu ab")
    }

    @Test func recordKeepsSystemFields() throws {
        let original = CKRecord(recordType: "ArticleState", recordID: ReadingSync.recordID(for: "abc"))
        let data = ReadingSync.systemFields(of: original)
        let restored = try #require(ReadingSync.record(fromSystemFields: data))
        #expect(restored.recordID == original.recordID)
    }
}
