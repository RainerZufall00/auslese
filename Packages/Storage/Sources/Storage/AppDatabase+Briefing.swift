import Foundation
import GRDB

extension AppDatabase {
    /// Ersetzt das gespeicherte Briefing vollständig (atomar, Beobachter sehen nie einen Zwischenstand).
    public func replaceBriefing(with entries: [BriefingEntry]) async throws {
        try await writer.write { db in
            try BriefingEntry.deleteAll(db)
            for entry in entries {
                try entry.insert(db)
            }
        }
    }

    public func observeBriefing() -> DatabaseObservation<Briefing> {
        observe { db in try Self.fetchBriefing(db) }
    }

    /// Nur die Plätze, ohne Artikel – zum Vergleichen mit einer neuen Auswahl.
    public func briefingEntries() async throws -> [BriefingEntry] {
        try await writer.read { db in try BriefingEntry.order(BriefingEntry.Columns.position).fetchAll(db) }
    }

    public func briefing() async throws -> Briefing {
        try await writer.read { db in try Self.fetchBriefing(db) }
    }

    private static func fetchBriefing(_ db: Database) throws -> Briefing {
        let items = try BriefingEntry
            // Mit Zusammenfassung: für „Kurz gefasst“, das Widget und „Tageslage vorlesen“.
            .including(required: BriefingEntry.article.select(Article.listColumns + [Column("summary")]).including(required: Article.source))
            .order(BriefingEntry.Columns.position)
            .asRequest(of: BriefingItem.self)
            .fetchAll(db)
        let bySection = Dictionary(grouping: items, by: \.section)
        return Briefing(
            generatedAt: items.first?.briefingEntry.generatedAt,
            topStories: bySection[.topStories] ?? [],
            travel: bySection[.travel] ?? [],
            forYou: bySection[.forYou] ?? [],
            more: bySection[.more] ?? []
        )
    }
}
