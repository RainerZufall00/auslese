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

    @Test func storeRequiresICloud() async throws {
        let payload = BackupPayload(sources: [], interests: [], region: nil, briefingConfiguration: nil, interestProfile: nil)
        let store = InMemoryBackupStore()
        try await store.save(payload)
        #expect(try await store.load()?.payload == payload)

        let offline = InMemoryBackupStore(available: false)
        await #expect(throws: BackupError.iCloudUnavailable) { try await offline.save(payload) }
    }
}
