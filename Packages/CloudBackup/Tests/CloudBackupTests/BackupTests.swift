import Foundation
import Storage
import Testing
@testable import CloudBackup

struct BackupTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func source(_ name: String, role: SourceRole = .interest) -> Source {
        Source(feedURL: URL(string: "https://\(name).example/feed")!, title: name, role: role, createdAt: now)
    }

    @Test func payloadRoundTrips() throws {
        var heise = source("heise", role: .overview)
        heise.mode = .highlights
        heise.velocityOverride = .essay
        heise.hasSubscription = true
        heise.category = "tech"
        let payload = BackupPayload(
            createdAt: now,
            sources: [heise],
            interests: ["tech", "selfhosting"],
            region: "stuttgart",
            briefingConfiguration: Data(#"{"forYouLimit":20}"#.utf8),
            interestProfile: [0.1, -0.2]
        )
        let decoded = try BackupPayload.decode(try payload.encoded())
        #expect(decoded == payload)
        #expect(decoded.sources.first?.hasSubscription == true)
        #expect(decoded.sources.first?.category == "tech")
    }

    @Test func restoreAddsMissingAndUpdatesExistingSources() async throws {
        let db = try AppDatabase.inMemory()
        try await db.insertSource(source("heise"))
        try await db.insertSource(source("lokal")) // nicht im Backup – bleibt erhalten

        var backedUp = source("heise", role: .overview)
        backedUp.hasSubscription = true
        let payload = BackupPayload(sources: [backedUp, source("golem")], interests: [], region: nil, briefingConfiguration: nil, interestProfile: [1, 0])

        let summary = try await db.restore(payload, now: now)
        #expect(summary == RestoreSummary(addedSources: 1, updatedSources: 1))

        let sources = Dictionary(uniqueKeysWithValues: try await db.sources().map { ($0.title, $0) })
        #expect(Set(sources.keys) == ["heise", "golem", "lokal"])
        #expect(sources["heise"]?.role == .overview)
        #expect(sources["heise"]?.hasSubscription == true)
        #expect(try await db.interestProfile()?.vector == [1, 0])
    }

    @Test func restoreKeepsAnExistingProfile() async throws {
        let db = try AppDatabase.inMemory()
        try await db.saveInterestProfile(InterestProfile(vector: [0, 1], lastInteractionID: 5, updatedAt: now))
        let payload = BackupPayload(sources: [], interests: [], region: nil, briefingConfiguration: nil, interestProfile: [1, 0])
        try await db.restore(payload, now: now)
        #expect(try await db.interestProfile()?.vector == [0, 1])
    }

    @Test func replacingRemovesSourcesMissingFromTheBackup() async throws {
        let db = try AppDatabase.inMemory()
        try await db.insertSource(source("heise"))
        try await db.insertSource(source("lokal"))
        try await db.saveInterestProfile(InterestProfile(vector: [0, 1], lastInteractionID: 5, updatedAt: now))
        let payload = BackupPayload(sources: [source("heise"), source("golem")], interests: [], region: nil, briefingConfiguration: nil, interestProfile: [1, 0])

        let losses = try await db.restoreLosses(payload)
        #expect(losses.sources.map(\.title) == ["lokal"])
        #expect(losses.savedArticles == 0)

        let summary = try await db.restore(payload, replacing: true, now: now)
        #expect(summary == RestoreSummary(addedSources: 1, updatedSources: 1, removedSources: 1))
        #expect(Set(try await db.sources().map(\.title)) == ["heise", "golem"])
        #expect(try await db.interestProfile()?.vector == [1, 0])
    }

    @Test func replacingDoesNotCountOldReadingAgain() async throws {
        let db = try AppDatabase.inMemory()
        let sourceID = try #require(try await db.insertSource(source("heise")).id)
        let article = try #require(try await db.insertNewArticles([Article(
            sourceID: sourceID, guid: "a", title: "Artikel", publishedAt: now, fetchedAt: now, expiresAt: now
        )]).first?.id)
        let read = try await db.log(Interaction(articleID: article, sourceID: sourceID, type: .readComplete))
        let payload = BackupPayload(sources: [source("heise")], interests: [], region: nil, briefingConfiguration: nil, interestProfile: [1, 0])
        try await db.restore(payload, replacing: true, now: now)
        // Sonst rechnet das Profil alles hier Gelesene noch einmal ein und überdeckt das wiederhergestellte.
        #expect(try await db.interestProfile()?.lastInteractionID == read.id)
    }

    @Test func storeRequiresICloud() async throws {
        let payload = BackupPayload(sources: [], interests: [], region: nil, briefingConfiguration: nil, interestProfile: nil)
        let store = InMemoryBackupStore()
        try await store.save(payload, id: "device-a")
        #expect(try await store.load(id: "device-a")?.payload == payload)

        let offline = InMemoryBackupStore(available: false)
        await #expect(throws: BackupError.iCloudUnavailable) { try await offline.save(payload, id: "device-a") }
    }

    @Test func eachDeviceKeepsItsOwnBackup() async throws {
        let store = InMemoryBackupStore()
        let iPad = BackupPayload(sources: [source("heise"), source("golem")], interests: [], region: nil, briefingConfiguration: nil, interestProfile: nil, deviceName: "iPad")
        let fresh = BackupPayload(sources: [], interests: [], region: nil, briefingConfiguration: nil, interestProfile: nil, deviceName: "iPhone")
        try await store.save(iPad, id: "device-ipad")
        try await store.save(fresh, id: "device-iphone")

        let backups = try await store.list()
        #expect(backups.map(\.id) == ["device-iphone", "device-ipad"])
        #expect(try await store.load(id: "device-ipad")?.payload.sources.count == 2)
    }

    @Test func olderPayloadsWithoutDeviceNameStillDecode() throws {
        let json = #"{"version":1,"createdAt":"2026-10-01T08:00:00Z","sources":[],"interests":["tech"]}"#
        let payload = try BackupPayload.decode(Data(json.utf8))
        #expect(payload.deviceName == nil)
        #expect(payload.interests == ["tech"])
    }
}
