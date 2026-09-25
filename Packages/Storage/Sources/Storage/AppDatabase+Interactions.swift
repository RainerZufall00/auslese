import Foundation
import GRDB

extension AppDatabase {
    @discardableResult
    public func log(_ interaction: Interaction) async throws -> Interaction {
        try await writer.write { db in
            var interaction = interaction
            try interaction.insert(db)
            return interaction
        }
    }

    /// Protokolliert eine Impression pro Artikel höchstens einmal.
    public func logImpressions(_ articles: [(articleID: Int64, sourceID: Int64)], at date: Date = .now) async throws {
        try await writer.write { db in
            for (articleID, sourceID) in articles {
                let seen = try !Interaction
                    .filter(Interaction.Columns.articleID == articleID)
                    .filter(Interaction.Columns.type == InteractionType.impression)
                    .isEmpty(db)
                if seen { continue }
                var interaction = Interaction(articleID: articleID, sourceID: sourceID, type: .impression, timestamp: date)
                try interaction.insert(db)
            }
        }
    }

    public func updateDwell(interactionID: Int64, seconds: Double) async throws {
        try await writer.write { db in
            _ = try Interaction
                .filter(id: interactionID)
                .updateAll(db, Column("dwellSeconds").set(to: seconds))
        }
    }

    /// Zähler pro Quelle für das Fenster `[now - window, now]` und das gleich lange Fenster davor.
    public func sourceStats(now: Date = .now, window: TimeInterval = 30 * 86400) async throws -> [SourceStats] {
        let since = now.addingTimeInterval(-window)
        let previousSince = since.addingTimeInterval(-window)
        return try await writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT source.*,
                  (SELECT COUNT(*) FROM interaction i
                     WHERE i.sourceID = source.id AND i.type = 'impression' AND i.timestamp >= :since) AS impressions,
                  (SELECT COUNT(DISTINCT i.articleID) FROM interaction i
                     WHERE i.sourceID = source.id AND i.type = 'open' AND i.timestamp >= :since) AS opens,
                  (SELECT COUNT(*) FROM article a
                     WHERE a.sourceID = source.id AND a.fetchedAt >= :since) AS articles,
                  (SELECT COUNT(DISTINCT i.articleID) FROM interaction i
                     WHERE i.sourceID = source.id AND i.type = 'open'
                       AND i.timestamp >= :previousSince AND i.timestamp < :since) AS previousOpens
                FROM source
                """,
                arguments: ["since": since, "previousSince": previousSince]
            )
            return try rows.map { row in
                SourceStats(
                    source: try Source(row: row),
                    impressions: row["impressions"],
                    opens: row["opens"],
                    articles: row["articles"],
                    previousOpens: row["previousOpens"]
                )
            }
        }
    }
}
