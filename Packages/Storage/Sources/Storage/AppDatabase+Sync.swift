import Foundation
import GRDB

/// Lesestand für den Abgleich zwischen Geräten (siehe `ArticleSyncState`).
extension AppDatabase {
    /// Hält den aktuellen Stand der Artikel fest, nachdem der Nutzer etwas geändert hat.
    /// - Parameter savedChangedAt: gesetzt, wenn sich „Gemerkt“ geändert hat.
    /// - Returns: die Schlüssel der geänderten Stände, zum Hochladen.
    @discardableResult
    public func captureSyncStates(articleIDs: [Int64], savedChangedAt: Date? = nil) async throws -> [String] {
        try await writer.write { db in
            let items = try Article
                .filter(ids: articleIDs)
                .including(required: Article.source)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
            return try items.map { try Self.capture($0, savedChangedAt: savedChangedAt, db) }
        }
    }

    /// Für den ersten Abgleich: alle gemerkten und die seit `readSince` gelesenen Artikel.
    /// Wer hier gemerkt ist, ohne dass der Abgleich davon weiß (vor dem Einschalten gemerkt), gilt als jetzt gemerkt –
    /// sonst würde ein Gerät, das den Artikel nur gelesen hat, das Merkzeichen entfernen.
    public func captureAllSyncStates(readSince: Date, now: Date = .now) async throws -> [String] {
        try await writer.write { db in
            let items = try Article
                .filter(Article.Columns.isSaved == true || Article.Columns.readAt >= readSince)
                .including(required: Article.source)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
            return try items.map { item in
                let known = try ArticleSyncState.fetchOne(db, key: ArticleSyncState.key(for: item.article))?.isSaved ?? false
                return try Self.capture(item, savedChangedAt: item.article.isSaved && !known ? now : nil, db)
            }
        }
    }

    private static func capture(_ item: ArticleItem, savedChangedAt: Date?, _ db: Database) throws -> String {
        let article = item.article
        let key = ArticleSyncState.key(for: article)
        let existing = try ArticleSyncState.fetchOne(db, key: key)
        var state = ArticleSyncState(
            url: article.url,
            guid: article.guid,
            feedURL: item.source.feedURL,
            title: article.title,
            sourceTitle: item.source.title,
            publishedAt: article.publishedAt,
            imageURL: article.imageURL,
            isSaved: article.isSaved,
            savedChangedAt: savedChangedAt ?? existing?.savedChangedAt,
            readAt: [article.readAt, existing?.readAt].compactMap { $0 }.min(),
            systemFields: existing?.systemFields
        )
        if savedChangedAt == nil, let existing {
            // Nur gelesen: „Gemerkt“ nicht mit einem alten Zeitstempel überschreiben.
            state.isSaved = existing.isSaved
        }
        try state.save(db)
        return key
    }

    public func syncState(key: String) async throws -> ArticleSyncState? {
        try await writer.read { db in try ArticleSyncState.fetchOne(db, key: key) }
    }

    /// Übernimmt einen Stand von einem anderen Gerät: mit dem lokalen zusammenführen, speichern und auf den Artikel
    /// anwenden. Kennt dieses Gerät einen gemerkten Artikel noch nicht, wird er unter derselben Quelle angelegt –
    /// sofern sie hier abonniert ist.
    /// - Returns: `true`, wenn der zusammengeführte Stand vom empfangenen abweicht und wieder hochgeladen werden muss.
    @discardableResult
    public func applyRemoteSyncState(_ remote: ArticleSyncState, now: Date = .now) async throws -> Bool {
        try await writer.write { db in
            let local = try ArticleSyncState.fetchOne(db, key: remote.key)
            var merged = local.map { remote.merged(with: $0) } ?? remote
            merged.systemFields = remote.systemFields

            let matching = try Self.articles(matching: merged, db)
            if !merged.isSaved, merged.savedChangedAt == nil, matching.contains(where: \.isSaved) {
                // Niemand hat das Merkzeichen je entfernt: Dann darf auch der Abgleich es nicht.
                merged.isSaved = true
                merged.savedChangedAt = now
            }
            try merged.save(db)
            for var article in matching {
                article.isSaved = merged.isSaved
                article.readAt = merged.readAt ?? article.readAt
                try article.update(db)
            }
            if matching.isEmpty, merged.isSaved,
               let source = try Source.filter(Source.Columns.feedURL == merged.feedURL).fetchOne(db),
               let sourceID = source.id {
                var article = Article(
                    sourceID: sourceID,
                    guid: merged.guid,
                    url: merged.url,
                    title: merged.title,
                    imageURL: merged.imageURL,
                    publishedAt: merged.publishedAt,
                    fetchedAt: now,
                    expiresAt: now, // gleich im Archiv – ins Briefing gehört er nicht mehr
                    readAt: merged.readAt,
                    isSaved: true
                )
                try article.insert(db)
            }
            return !merged.hasSameState(as: remote)
        }
    }

    /// Auf einem anderen Gerät gelöscht: nur den Abgleich-Stand entfernen, der Artikel bleibt, wie er ist.
    public func deleteSyncState(key: String) async throws {
        try await writer.write { db in _ = try ArticleSyncState.deleteOne(db, key: key) }
    }

    public func setSyncSystemFields(_ data: Data?, key: String) async throws {
        try await writer.write { db in
            _ = try ArticleSyncState.filter(key: key).updateAll(db, ArticleSyncState.Columns.systemFields.set(to: data))
        }
    }

    /// Nach einem Kontowechsel oder wenn die iCloud-Daten gelöscht wurden: Die Stände bleiben, werden aber neu hochgeladen.
    public func clearSyncSystemFields() async throws -> [String] {
        try await writer.write { db in
            _ = try ArticleSyncState.updateAll(db, ArticleSyncState.Columns.systemFields.set(to: nil))
            return try String.fetchAll(db, ArticleSyncState.select(ArticleSyncState.Columns.key))
        }
    }

    /// Nicht gemerkt, vor `date` gelesen und auch nicht kürzlich entmerkt – braucht kein Gerät mehr. Werden lokal
    /// entfernt. Ein frisch entmerkter Stand bleibt, bis alle Geräte ihn sicher abgeholt haben: Käme bei einem lange
    /// offline gewesenen Gerät nur noch die Löschung an, bliebe der Artikel dort gemerkt.
    /// - Returns: die Schlüssel, um sie auch in iCloud zu löschen.
    public func pruneSyncStates(readBefore date: Date) async throws -> [String] {
        try await writer.write { db in
            let stale = ArticleSyncState
                .filter(ArticleSyncState.Columns.isSaved == false)
                .filter(ArticleSyncState.Columns.readAt == nil || ArticleSyncState.Columns.readAt < date)
                .filter(ArticleSyncState.Columns.savedChangedAt == nil || ArticleSyncState.Columns.savedChangedAt < date)
            let keys = try String.fetchAll(db, stale.select(ArticleSyncState.Columns.key))
            _ = try stale.deleteAll(db)
            return keys
        }
    }

    /// Artikel mit derselben URL (bei jeder Quelle) oder derselben GUID bei derselben Quelle.
    static func articles(matching state: ArticleSyncState, _ db: Database) throws -> [Article] {
        if let url = state.url {
            let byURL = try Article.filter(Article.Columns.url == url).fetchAll(db)
            if !byURL.isEmpty { return byURL }
        }
        return try Article
            .filter(Article.Columns.guid == state.guid)
            .joining(required: Article.source.filter(Source.Columns.feedURL == state.feedURL))
            .fetchAll(db)
    }

    /// Beim Speichern neuer Artikel: Was ein anderes Gerät schon gemerkt oder gelesen hat, gleich übernehmen.
    static func applySyncState(to article: inout Article, _ db: Database) throws {
        guard let state = try ArticleSyncState.fetchOne(db, key: ArticleSyncState.key(for: article)) else { return }
        article.isSaved = state.isSaved
        article.readAt = state.readAt ?? article.readAt
    }
}
