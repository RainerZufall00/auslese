import Foundation
import Testing
@testable import Storage

struct WidgetSnapshotTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func buildsFromBriefingAndRoundTrips() async throws {
        let db = try AppDatabase.inMemory()
        let source = try await db.insertSource(Source(feedURL: URL(string: "https://s.example")!, title: "SPIEGEL", createdAt: now))
        let articles = try await db.insertNewArticles([
            Article(sourceID: source.id!, guid: "1", title: "Top", publishedAt: now, expiresAt: now.addingTimeInterval(3600), isPaywalled: true),
            Article(sourceID: source.id!, guid: "2", title: "Für dich", publishedAt: now, expiresAt: now.addingTimeInterval(3600)),
        ])
        try await db.replaceBriefing(with: [
            BriefingEntry(section: .topStories, position: 0, articleID: articles[0].id!, generatedAt: now, clusterSize: 4),
            BriefingEntry(section: .forYou, position: 1, articleID: articles[1].id!, generatedAt: now),
        ])
        let snapshot = WidgetSnapshot(briefing: try await db.briefing())
        #expect(snapshot.items(limit: 5).map(\.title) == ["Top", "Für dich"])
        #expect(snapshot.topStories.first?.isPaywalled == true)
        #expect(snapshot.topStories.first?.clusterSize == 4)

        let url = FileManager.default.temporaryDirectory.appending(path: "snapshot-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try snapshot.write(to: url))
        #expect(WidgetSnapshot.read(from: url) == snapshot)
        // Unveränderter Inhalt: kein erneutes Schreiben, kein Widget-Reload.
        var later = snapshot
        later.generatedAt = now.addingTimeInterval(60)
        #expect(try later.write(to: url) == false)
    }
}
