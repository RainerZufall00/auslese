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

    @Test func recordKeepsSystemFields() throws {
        let original = CKRecord(recordType: "ArticleState", recordID: ReadingSync.recordID(for: "abc"))
        let data = ReadingSync.systemFields(of: original)
        let restored = try #require(ReadingSync.record(fromSystemFields: data))
        #expect(restored.recordID == original.recordID)
    }
}
