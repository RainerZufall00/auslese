import Foundation
import GRDB

/// Zugriff auf die lokale SQLite-Datenbank. Alle Lese- und Schreibzugriffe laufen hierüber.
public struct AppDatabase: Sendable {
    let writer: any DatabaseWriter

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// Datenbank im Application-Support-Verzeichnis.
    public static func onDisk(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pool = try DatabasePool(path: url.path, configuration: configuration)
        return try AppDatabase(pool)
    }

    /// Für Tests und Vorschauen.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue(configuration: configuration))
    }

    private static var configuration: Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        return config
    }
}

// MARK: - Schema

extension AppDatabase {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = true
        #endif

        migrator.registerMigration("v1") { db in
            try db.create(table: "source") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("feedURL", .text).notNull().unique()
                t.column("siteURL", .text)
                t.column("title", .text).notNull()
                t.column("role", .text).notNull().defaults(to: SourceRole.interest.rawValue)
                t.column("velocity", .text).notNull().defaults(to: Velocity.article.rawValue)
                t.column("velocityOverride", .text)
                t.column("mode", .text).notNull().defaults(to: SourceMode.normal.rawValue)
                t.column("etag", .text)
                t.column("lastModified", .text)
                t.column("lastFetchedAt", .datetime)
                t.column("lastNewArticleAt", .datetime)
                t.column("health", .text).notNull().defaults(to: SourceHealth.healthy.rawValue)
                t.column("lastError", .text)
                t.column("consecutiveFailures", .integer).notNull().defaults(to: 0)
                t.column("failingSince", .datetime)
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "article") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("source", onDelete: .cascade).notNull()
                t.column("guid", .text).notNull()
                t.column("url", .text)
                t.column("title", .text).notNull()
                t.column("author", .text)
                t.column("excerpt", .text)
                t.column("content", .text)
                t.column("imageURL", .text)
                t.column("wordCount", .integer).notNull().defaults(to: 0)
                t.column("publishedAt", .datetime).notNull().indexed()
                t.column("fetchedAt", .datetime).notNull()
                t.column("expiresAt", .datetime).notNull().indexed()
                t.column("readAt", .datetime)
                t.column("isSaved", .boolean).notNull().defaults(to: false)
                t.uniqueKey(["sourceID", "guid"])
            }
            // Zweiter Duplikatschutz: dieselbe URL pro Quelle nur einmal (NULL-Werte sind erlaubt).
            try db.create(index: "article_on_sourceID_url", on: "article", columns: ["sourceID", "url"], unique: true)

            try db.create(virtualTable: "articleFTS", using: FTS5()) { t in
                t.synchronize(withTable: "article")
                t.tokenizer = .unicode61()
                t.column("title")
                t.column("author")
                t.column("excerpt")
            }

            try db.create(table: "interaction") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("article", onDelete: .cascade).notNull()
                t.belongsTo("source", onDelete: .cascade).notNull()
                t.column("type", .text).notNull()
                t.column("dwellSeconds", .double)
                t.column("timestamp", .datetime).notNull()
            }
            try db.create(index: "interaction_on_type_timestamp", on: "interaction", columns: ["type", "timestamp"])

            try db.create(table: "briefingEntry") { t in
                t.column("section", .text).notNull()
                t.column("position", .integer).notNull()
                t.belongsTo("article", onDelete: .cascade).notNull()
                t.column("generatedAt", .datetime).notNull()
                t.primaryKey(["section", "position"])
            }

            try db.create(table: "hygieneSuggestion") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("source", onDelete: .cascade).notNull()
                t.column("kind", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("resolvedAt", .datetime)
                t.column("resolution", .text)
            }
        }

        // Phase 2: Embeddings, Cluster, Interessenprofil, Begründungen im Briefing.
        migrator.registerMigration("v2") { db in
            try db.create(table: "cluster") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("representativeArticleID", .integer)
                t.column("sourceCount", .integer).notNull().defaults(to: 1)
                t.column("createdAt", .datetime).notNull()
            }
            try db.alter(table: "article") { t in
                t.add(column: "embedding", .blob)
                t.add(column: "clusterID", .integer).references("cluster", onDelete: .setNull).indexed()
            }
            try db.create(table: "interestProfile") { t in
                t.primaryKey("id", .integer)
                t.column("vector", .blob).notNull()
                t.column("lastInteractionID", .integer).notNull().defaults(to: 0)
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "interestSeed") { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull()
                t.column("vector", .blob).notNull()
            }
            try db.alter(table: "briefingEntry") { t in
                t.add(column: "reasonKind", .text)
                t.add(column: "reasonValue", .text)
                t.add(column: "clusterSize", .integer).notNull().defaults(to: 1)
            }
        }

        // Werbung, Bezahlschranken, Volltext aus dem Lesemodus.
        migrator.registerMigration("v3") { db in
            try db.alter(table: "article") { t in
                t.add(column: "isSponsored", .boolean).notNull().defaults(to: false)
                t.add(column: "isPaywalled", .boolean).notNull().defaults(to: false)
                t.add(column: "fullContent", .text)
                t.add(column: "fullTextFetchedAt", .datetime)
            }
            try db.alter(table: "source") { t in
                t.add(column: "hasSubscription", .boolean).notNull().defaults(to: false)
            }
        }

        migrator.registerMigration("v4") { db in
            try db.alter(table: "source") { t in
                t.add(column: "category", .text)
            }
        }

        migrator.registerMigration("v5") { db in
            try db.alter(table: "article") { t in
                t.add(column: "isNonArticle", .boolean).notNull().defaults(to: false)
                t.add(column: "summary", .text)
                t.add(column: "summaryAttemptedAt", .datetime)
            }
            // Bestehende Sendungen und Übersichten mit wiederkehrendem Titel gleich mit erkennen.
            try db.execute(sql: """
                UPDATE article SET isNonArticle = 1
                WHERE wordCount < 30 AND EXISTS (
                    SELECT 1 FROM article other
                    WHERE other.sourceID = article.sourceID AND other.id != article.id
                      AND lower(other.title) = lower(article.title)
                )
                """)
        }

        migrator.registerMigration("v6") { db in
            try db.create(table: "articleSyncState") { t in
                t.primaryKey("key", .text)
                t.column("url", .text)
                t.column("guid", .text).notNull()
                t.column("feedURL", .text).notNull()
                t.column("title", .text).notNull()
                t.column("sourceTitle", .text).notNull()
                t.column("publishedAt", .datetime).notNull()
                t.column("imageURL", .text)
                t.column("isSaved", .boolean).notNull().defaults(to: false)
                t.column("savedChangedAt", .datetime)
                t.column("readAt", .datetime)
                t.column("systemFields", .blob)
            }
            // Gemerktes von anderen Geräten wird über die URL zugeordnet, quellenübergreifend.
            try db.create(index: "article_on_url", on: "article", columns: ["url"])
        }

        migrator.registerMigration("v7") { db in
            try db.alter(table: "source") { t in
                t.add(column: "showsPaywalled", .boolean).notNull().defaults(to: false)
            }
        }

        migrator.registerMigration("v8") { db in
            try db.alter(table: "article") { t in
                t.add(column: "paywallCheckedAt", .datetime)
            }
            // Vom Lesemodus erkannte Bezahlartikel zählen mit – sonst gälte SPIEGEL nach dem Update als unbekannt.
            try db.execute(sql: "UPDATE article SET paywallCheckedAt = fullTextFetchedAt WHERE isPaywalled = 1 AND fullTextFetchedAt IS NOT NULL")
            // `sourceStats` zählt je Quelle – ohne diesen Index wächst jedes Briefing mit den Impressionen.
            try db.create(index: "interaction_on_sourceId_type_timestamp", on: "interaction", columns: ["sourceId", "type", "timestamp"])
            try db.drop(index: "interaction_on_sourceId")
        }

        migrator.registerMigration("v9") { db in
            try db.alter(table: "article") { t in
                t.add(column: "feedRank", .integer)
            }
            try db.alter(table: "source") { t in
                t.add(column: "isEditorial", .boolean).notNull().defaults(to: false)
            }
        }

        migrator.registerMigration("v10") { db in
            try db.alter(table: "article") { t in
                t.add(column: "fullTextFailure", .text)
            }
        }

        migrator.registerMigration("v11") { db in
            try db.alter(table: "article") { t in
                t.add(column: "isNotLocalNews", .boolean).notNull().defaults(to: false)
            }
        }

        migrator.registerMigration("v12") { db in
            try db.alter(table: "article") { t in
                t.add(column: "isSoftNews", .boolean).notNull().defaults(to: false)
            }
        }

        return migrator
    }
}

/// Asynchrone Folge von Datenbankständen; liefert sofort den aktuellen Wert und danach jede Änderung.
/// Bewusst ein Standardtyp, damit die UI nichts von GRDB wissen muss.
public typealias DatabaseObservation<Value> = AsyncThrowingStream<Value, any Error>

extension AppDatabase {
    /// Meldet nur echte Änderungen – beim Aktualisieren schreibt die App oft, ohne dass sich eine Liste ändert
    /// (Embeddings, Cluster, Volltexte). So muss die Oberfläche nicht jedes Mal neu zeichnen.
    func observe<Value: Sendable & Equatable>(_ fetch: @escaping @Sendable (Database) throws -> Value) -> DatabaseObservation<Value> {
        start(ValueObservation.tracking(fetch).removeDuplicates())
    }

    func observe<Value: Sendable>(_ fetch: @escaping @Sendable (Database) throws -> Value) -> DatabaseObservation<Value> {
        start(ValueObservation.tracking(fetch))
    }

    private func start<Reducer: ValueReducer>(_ observation: ValueObservation<Reducer>) -> DatabaseObservation<Reducer.Value>
    where Reducer.Value: Sendable {
        let writer = writer
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let cancellable = observation.start(
                in: writer,
                scheduling: .async(onQueue: .global(qos: .userInitiated)),
                onError: { continuation.finish(throwing: $0) },
                onChange: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in cancellable.cancel() }
        }
    }
}
