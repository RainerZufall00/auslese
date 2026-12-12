import Foundation
import GRDB

extension AppDatabase {
    public func sources() async throws -> [Source] {
        try await writer.read { db in
            try Source.order(Source.Columns.title.collating(.localizedCaseInsensitiveCompare)).fetchAll(db)
        }
    }

    public func source(id: Int64) async throws -> Source? {
        try await writer.read { db in try Source.fetchOne(db, id: id) }
    }

    /// Legt eine Quelle an. Existiert die Feed-URL bereits, wird die vorhandene Quelle zurückgegeben.
    @discardableResult
    public func insertSource(_ source: Source) async throws -> Source {
        try await writer.write { db in
            if let existing = try Source.filter(Source.Columns.feedURL == source.feedURL).fetchOne(db) {
                return existing
            }
            var source = source
            try source.insert(db)
            return source
        }
    }

    public func updateSource(_ source: Source) async throws {
        try await writer.write { db in try source.update(db) }
    }

    /// Schreibt nur die vom Nutzer einstellbaren Felder zurück.
    public func updateSettings(of source: Source) async throws {
        try await writer.write { db in
            try source.update(db, columns: ["title", "role", "mode", "velocityOverride", "hasSubscription", "category", "showsPaywalled"])
        }
    }

    /// Schreibt nur den Abrufstatus zurück, damit parallele Änderungen des Nutzers (Rolle, Titel …) erhalten bleiben.
    /// Ist die Quelle inzwischen entfolgt, passiert nichts.
    public func updateFetchState(of source: Source) async throws {
        try await writer.write { db in
            guard let id = source.id, try Source.exists(db, id: id) else { return }
            try source.update(db, columns: [
                "siteURL", "etag", "lastModified", "lastFetchedAt", "health",
                "lastError", "consecutiveFailures", "failingSince",
            ])
        }
    }

    /// Ordnet Quellen ohne Thema eins zu (z. B. aus dem Katalog); vorhandene Zuordnungen bleiben unberührt.
    public func assignMissingCategories(_ categoryForFeedURL: @Sendable (URL) -> String?) async throws {
        try await writer.write { db in
            for source in try Source.filter(Source.Columns.category == nil).fetchAll(db) {
                guard let id = source.id, let category = categoryForFeedURL(source.feedURL) else { continue }
                _ = try Source.filter(id: id).updateAll(db, Source.Columns.category.set(to: category))
            }
        }
    }

    /// Zieht Abos auf neue Feed-Adressen um (alt → neu). Conditional-GET-Stand wird verworfen; Artikel bleiben
    /// bei ihrer Quelle. Ist die neue Adresse schon abonniert, bleibt die alte Quelle, wie sie ist.
    /// - Returns: die tatsächlich umgezogenen Adressen.
    @discardableResult
    public func moveFeeds(_ moves: [URL: URL]) async throws -> [URL: URL] {
        try await writer.write { db in
            var moved: [URL: URL] = [:]
            for (old, new) in moves {
                guard let source = try Source.filter(Source.Columns.feedURL == old).fetchOne(db), let id = source.id,
                      try Source.filter(Source.Columns.feedURL == new).fetchCount(db) == 0 else { continue }
                _ = try Source.filter(id: id).updateAll(db,
                    Source.Columns.feedURL.set(to: new),
                    Column("etag").set(to: nil),
                    Column("lastModified").set(to: nil))
                moved[old] = new
            }
            return moved
        }
    }

    public func updateVelocity(_ velocity: Velocity, sourceID: Int64) async throws {
        try await writer.write { db in
            _ = try Source.filter(id: sourceID).updateAll(db, Column("velocity").set(to: velocity))
        }
    }

    /// Entfernt eine Quelle samt ihrer Artikel. Nur auf ausdrücklichen Wunsch des Nutzers aufrufen.
    /// Löscht die Quelle samt Artikeln. Geschichten, an denen sie beteiligt war, zählen danach eine Quelle weniger.
    public func deleteSource(id: Int64) async throws {
        try await writer.write { db in
            let clusters = try Int64.fetchSet(db, Article
                .select(Article.Columns.clusterID)
                .filter(Article.Columns.sourceID == id && Article.Columns.clusterID != nil))
            _ = try Source.deleteOne(db, id: id)
            try Self.recount(clusters: clusters, db)
        }
    }

    public func observeSources() -> DatabaseObservation<[Source]> {
        observe { db in
            try Source.order(Source.Columns.title.collating(.localizedCaseInsensitiveCompare)).fetchAll(db)
        }
    }
}
