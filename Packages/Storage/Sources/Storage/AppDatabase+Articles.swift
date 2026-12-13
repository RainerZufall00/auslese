import Foundation
import GRDB

/// Ergebnis des Lesemodus für einen Artikel.
public struct FullTextResult: Sendable {
    public var articleID: Int64
    public var content: String?
    public var isAccessibleForFree: Bool?
    /// Warum es keinen Volltext gab; ohne Inhalt und ohne Grund gilt `.unreadable`.
    public var failure: FullTextFailure?

    public init(articleID: Int64, content: String?, isAccessibleForFree: Bool?, failure: FullTextFailure? = nil) {
        self.articleID = articleID
        self.content = content
        self.isAccessibleForFree = isAccessibleForFree
        self.failure = failure
    }
}

/// Wo die Einträge eines Feeds beim letzten Abruf standen, und ob er redaktionell sortiert ist.
public struct FeedPositions: Sendable {
    public var sourceID: Int64
    /// Position je GUID bzw. URL, oben zuerst.
    public var entries: [(guid: String, url: URL?, rank: Int)]
    public var isEditorial: Bool

    public init(sourceID: Int64, entries: [(guid: String, url: URL?, rank: Int)], isEditorial: Bool) {
        self.sourceID = sourceID
        self.entries = entries
        self.isEditorial = isEditorial
    }
}

extension AppDatabase {
    /// Speichert nur Artikel, die pro Quelle weder über `guid` noch über `url` bekannt sind.
    /// - Parameter positions: Danach, im selben Schreibvorgang, die Position jedes Eintrags im Feed (`Article.feedRank`).
    /// - Returns: Die tatsächlich neu gespeicherten Artikel.
    @discardableResult
    public func insertNewArticles(_ articles: [Article], positions: [FeedPositions] = []) async throws -> [Article] {
        try await writer.write { db in
            var inserted: [Article] = []
            for var article in articles {
                if try Self.isKnown(article, db) { continue }
                // Derselbe kurze Titel immer wieder („tagesschau in 100 Sekunden“, „Presseschau“): eine Sendung, kein Artikel.
                if article.wordCount < Article.nonArticleMaxWords {
                    let sameTitle = Article
                        .filter(Article.Columns.sourceID == article.sourceID)
                        .filter(Article.Columns.title.lowercased == article.title.lowercased())
                    if try !sameTitle.isEmpty(db) {
                        article.isNonArticle = true
                        _ = try sameTitle.updateAll(db, Article.Columns.isNonArticle.set(to: true))
                    }
                }
                try Self.applySyncState(to: &article, db)
                try article.insert(db)
                inserted.append(article)
            }

            let newestBySource = Dictionary(grouping: inserted, by: \.sourceID)
                .mapValues { $0.map(\.publishedAt).max()! }
            for (sourceID, newest) in newestBySource {
                guard var source = try Source.fetchOne(db, id: sourceID) else { continue }
                if source.lastNewArticleAt.map({ $0 < newest }) ?? true {
                    source.lastNewArticleAt = newest
                    try source.update(db)
                }
            }
            for feed in positions {
                try Self.updateFeedRanks(feed, db)
            }
            return inserted
        }
    }

    /// Artikel, die nicht mehr im Feed stehen, verlieren ihre Position. Geschrieben wird nur, was sich ändert –
    /// jeder Schreibvorgang ließe sonst alle offenen Listen und das Briefing neu laden.
    private static func updateFeedRanks(_ feed: FeedPositions, _ db: Database) throws {
        var wanted: [Int64: Int] = [:]
        for entry in feed.entries {
            var sameIdentity = Article.Columns.guid == entry.guid
            if let url = entry.url {
                sameIdentity = sameIdentity || Article.Columns.url == url
            }
            for id in try Int64.fetchAll(db, Article.select(Article.Columns.id).filter(Article.Columns.sourceID == feed.sourceID).filter(sameIdentity)) {
                wanted[id] = min(wanted[id] ?? entry.rank, entry.rank)
            }
        }
        let current = try Row.fetchAll(db, Article
            .select(Article.Columns.id, Article.Columns.feedRank)
            .filter(Article.Columns.sourceID == feed.sourceID && Article.Columns.feedRank != nil))
        var stale: [Int64] = []
        for row in current {
            let id: Int64 = row[0]
            let rank: Int = row[1]
            if let new = wanted[id] {
                if new == rank { wanted[id] = nil }
            } else {
                stale.append(id)
            }
        }
        if !stale.isEmpty {
            try Article.filter(ids: stale).updateAll(db, Article.Columns.feedRank.set(to: nil))
        }
        for (id, rank) in wanted {
            try Article.filter(id: id).updateAll(db, Article.Columns.feedRank.set(to: rank))
        }
        try Source
            .filter(id: feed.sourceID)
            .filter(Column("isEditorial") != feed.isEditorial)
            .updateAll(db, Column("isEditorial").set(to: feed.isEditorial))
    }

    private static func isKnown(_ article: Article, _ db: Database) throws -> Bool {
        var sameIdentity = Article.Columns.guid == article.guid
        if let url = article.url {
            sameIdentity = sameIdentity || Article.Columns.url == url
        }
        return try !Article
            .filter(Article.Columns.sourceID == article.sourceID)
            .filter(sameIdentity)
            .isEmpty(db)
    }

    /// Die Artikel, die `insertNewArticles` tatsächlich speichern würde.
    public func unknownArticles(_ articles: [Article]) async throws -> [Article] {
        try await writer.read { db in try articles.filter { try !Self.isKnown($0, db) } }
    }

    /// Veröffentlichungsdaten der neuesten Artikel einer Quelle, für die Velocity-Schätzung.
    public func recentPublishDates(sourceID: Int64, limit: Int = 50) async throws -> [Date] {
        try await writer.read { db in
            try Date.fetchAll(
                db,
                Article
                    .select(Article.Columns.publishedAt)
                    .filter(Article.Columns.sourceID == sourceID)
                    .order(Article.Columns.publishedAt.desc)
                    .limit(limit)
            )
        }
    }

    public func articles(sourceID: Int64, publishedSince date: Date) async throws -> [Article] {
        try await writer.read { db in
            try Article
                .filter(Article.Columns.sourceID == sourceID)
                .filter(Article.Columns.publishedAt >= date)
                .fetchAll(db)
        }
    }

    public func updateExpiry(_ expiryByArticleID: [Int64: Date]) async throws {
        try await writer.write { db in
            for (id, expiresAt) in expiryByArticleID {
                _ = try Article.filter(id: id).updateAll(db, Article.Columns.expiresAt.set(to: expiresAt))
            }
        }
    }

    public func article(id: Int64) async throws -> ArticleItem? {
        try await writer.read { db in
            try Article
                .filter(id: id)
                .including(required: Article.source)
                .asRequest(of: ArticleItem.self)
                .fetchOne(db)
        }
    }

    /// Die neuesten Artikel mit mindestens so vielen Wörtern – z. B. für Tests der Zusammenfassung.
    public func recentArticles(minWordCount: Int, limit: Int) async throws -> [ArticleItem] {
        try await writer.read { db in
            try Article
                .filter(Column("wordCount") >= minWordCount || Column("fullContent") != nil)
                .including(required: Article.source)
                .order(Article.Columns.publishedAt.desc)
                .limit(limit)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
        }
    }

    public func observeArticle(id: Int64) -> DatabaseObservation<ArticleItem?> {
        observe { db in
            try Article
                .filter(id: id)
                .including(required: Article.source)
                .asRequest(of: ArticleItem.self)
                .fetchOne(db)
        }
    }

    /// Alle Artikel, deren Lebensdauer noch nicht abgelaufen ist, jede Seite nur einmal. Werbung, Sendungen und
    /// Übersichten kommen nie ins Briefing.
    public func briefingCandidates(now: Date = .now) async throws -> [ArticleItem] {
        try await writer.read { db in
            try Article
                .filter(Article.Columns.expiresAt > now)
                .filter(Article.Columns.isSponsored == false)
                .filter(Article.Columns.isNonArticle == false)
                .select(Article.listColumns + [Article.Columns.embedding, Article.Columns.feedRank])
                .including(required: Article.source)
                .order(Article.Columns.publishedAt.desc)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
                .uniquedByStory()
        }
    }

    /// Artikel aus `ids`, für die der Lesemodus sich lohnt: kurzer Feed-Text, noch nie versucht.
    public func articlesNeedingFullText(among ids: [Int64], maxWordCount: Int) async throws -> [Article] {
        try await writer.read { db in
            try Article
                .filter(ids: ids)
                .filter(Article.Columns.fullTextFetchedAt == nil)
                .filter(Column("wordCount") < maxWordCount)
                .filter(Article.Columns.url != nil)
                .fetchAll(db)
        }
    }

    /// Wie viele Artikel der Quelle seit `date` auf der Artikelseite geprüft wurden und wie viele davon Bezahlartikel waren.
    public func paywallHistory(sourceID: Int64, since date: Date) async throws -> (checked: Int, locked: Int) {
        try await writer.read { db in
            let row = try Row.fetchOne(
                db,
                sql: """
                SELECT COUNT(paywallCheckedAt) AS checked, COALESCE(SUM(paywallCheckedAt IS NOT NULL AND isPaywalled), 0) AS locked
                FROM article WHERE sourceId = ? AND fetchedAt >= ?
                """,
                arguments: [sourceID, date]
            )
            return (row?["checked"] ?? 0, row?["locked"] ?? 0)
        }
    }

    /// Aktuelle Anrisse ohne Auskunft der Artikelseite, neueste zuerst – ohne Quellen mit Abo.
    public func articlesNeedingPaywallCheck(maxWordCount: Int, now: Date = .now) async throws -> [Article] {
        try await writer.read { db in
            try Article
                .select(Article.listColumns)
                .filter(Article.Columns.expiresAt > now)
                .filter(Article.Columns.isPaywalled == false)
                .filter(Article.Columns.paywallCheckedAt == nil)
                .filter(Column("wordCount") < maxWordCount)
                .filter(Article.Columns.url != nil)
                .joining(required: Article.source.filter(Column("hasSubscription") == false))
                .order(Article.Columns.publishedAt.desc)
                .fetchAll(db)
        }
    }

    /// Speichert die Auskunft der Artikelseiten. `nil` = die Seite sagt nichts, der Artikel gilt trotzdem als geprüft.
    public func savePaywallChecks(_ checks: [Int64: Bool?], at date: Date = .now) async throws {
        guard !checks.isEmpty else { return }
        try await writer.write { db in
            for (id, isFree) in checks {
                var assignments = [Article.Columns.paywallCheckedAt.set(to: date)]
                if let isFree { assignments.append(Article.Columns.isPaywalled.set(to: !isFree)) }
                _ = try Article.filter(id: id).updateAll(db, assignments)
            }
        }
    }

    /// Speichert das Ergebnis des Lesemodus. `isAccessibleForFree` überschreibt die Einschätzung aus dem Feed.
    public func saveFullText(articleID: Int64, content: String?, isAccessibleForFree: Bool?, failure: FullTextFailure? = nil, at date: Date = .now) async throws {
        try await saveFullTexts([FullTextResult(articleID: articleID, content: content, isAccessibleForFree: isAccessibleForFree, failure: failure)], at: date)
    }

    /// Gibt gescheiterte Volltexte einer Website für einen neuen Versuch frei – etwa nachdem man dort selbst einer
    /// Cookie-Abfrage zugestimmt oder sich angemeldet hat. Der Reader und der Vorab-Download holen sie dann neu.
    /// - Parameter site: Domain wie `golem.de`; Subdomains zählen mit.
    public func resetFailedFullTexts(site: String) async throws {
        try await writer.write { db in
            try db.execute(
                sql: """
                UPDATE article SET fullTextFetchedAt = NULL, fullTextFailure = NULL
                WHERE fullContent IS NULL AND fullTextFetchedAt IS NOT NULL
                  AND (url LIKE 'https://' || ? || '/%' OR url LIKE 'https://%.' || ? || '/%'
                       OR url LIKE 'http://' || ? || '/%' OR url LIKE 'http://%.' || ? || '/%')
                """,
                arguments: [site, site, site, site]
            )
        }
    }

    /// Mehrere Ergebnisse in einem Rutsch – so laden sich die Listen nur einmal neu.
    public func saveFullTexts(_ results: [FullTextResult], at date: Date = .now) async throws {
        guard !results.isEmpty else { return }
        try await writer.write { db in
            for result in results {
                var assignments = [
                    Article.Columns.fullTextFetchedAt.set(to: date),
                    Column("fullTextFailure").set(to: result.content == nil ? (result.failure ?? .unreadable).rawValue : nil),
                ]
                if let content = result.content { assignments.append(Column("fullContent").set(to: content)) }
                if let free = result.isAccessibleForFree {
                    assignments.append(Article.Columns.isPaywalled.set(to: !free))
                    assignments.append(Article.Columns.paywallCheckedAt.set(to: date))
                }
                _ = try Article.filter(id: result.articleID).updateAll(db, assignments)
            }
        }
    }

    public func markRead(_ articleIDs: [Int64], at date: Date = .now) async throws {
        try await writer.write { db in
            _ = try Article
                .filter(ids: articleIDs)
                .filter(Article.Columns.readAt == nil)
                .updateAll(db, Article.Columns.readAt.set(to: date))
        }
    }

    /// Speichert eine Zusammenfassung – oder `nil`, wenn es nicht geklappt hat (dann wird es nicht erneut versucht).
    public func saveSummary(articleID: Int64, summary: String?, at date: Date = .now) async throws {
        try await writer.write { db in
            _ = try Article.filter(id: articleID).updateAll(db,
                Column("summary").set(to: summary),
                Column("summaryAttemptedAt").set(to: date))
        }
    }

    public func setSaved(_ isSaved: Bool, articleID: Int64) async throws {
        try await writer.write { db in
            _ = try Article
                .filter(id: articleID)
                .updateAll(db, Article.Columns.isSaved.set(to: isSaved))
        }
    }

    /// Artikel aller Quellen eines Themas, neueste zuerst – ohne Werbung und Sendungen. `nil`: Quellen ohne Thema.
    public func observeArticles(category: String?, limit: Int = 300) -> DatabaseObservation<[ArticleItem]> {
        observe { db in
            try Article
                .select(Article.listColumns)
                .filter(Article.Columns.isSponsored == false)
                .filter(Article.Columns.isNonArticle == false)
                .including(required: Article.source.filter(Source.Columns.category == category))
                .order(Article.Columns.publishedAt.desc)
                .limit(limit)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
        }
    }

    /// Wie viele gemerkte Artikel zu diesen Quellen gehören – für Warnungen vor dem Entfernen.
    public func savedArticleCount(sourceIDs: [Int64]) async throws -> Int {
        try await writer.read { db in
            try Article
                .filter(sourceIDs.contains(Article.Columns.sourceID) && Article.Columns.isSaved == true)
                .fetchCount(db)
        }
    }

    public func observeSavedArticles() -> DatabaseObservation<[ArticleItem]> {
        observe { db in
            try Article
                .filter(Article.Columns.isSaved == true)
                .select(Article.listColumns)
                .including(required: Article.source)
                .order(Article.Columns.publishedAt.desc)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
        }
    }

    /// Alles, was gerade aktuell ist – genau die Artikel, aus denen das Briefing auswählt. Neueste zuerst.
    /// `now` wird bei jeder Änderung neu gelesen: Die Beobachtung kann stundenlang laufen.
    public func observeCurrentArticles(now: @escaping @Sendable () -> Date = { .now }, limit: Int = 500) -> DatabaseObservation<[ArticleItem]> {
        observe { db in
            try Article
                .filter(Article.Columns.expiresAt > now())
                .filter(Article.Columns.isSponsored == false)
                .filter(Article.Columns.isNonArticle == false)
                .select(Article.listColumns)
                .including(required: Article.source)
                .order(Article.Columns.publishedAt.desc)
                .limit(limit)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
                .uniquedByStory()
        }
    }

    /// Alles Aktuelle aus bestimmten Quellen, neueste zuerst – die Seite eines Reiseziels im Urlaubsmodus.
    public func observeCurrentArticles(feeds: Set<URL>, now: @escaping @Sendable () -> Date = { .now }, limit: Int = 300) -> DatabaseObservation<[ArticleItem]> {
        observe { db in
            try Article
                .filter(Article.Columns.expiresAt > now())
                .filter(Article.Columns.isSponsored == false)
                .filter(Article.Columns.isNonArticle == false)
                .select(Article.listColumns)
                .including(required: Article.source.filter(feeds.contains(Source.Columns.feedURL)))
                .order(Article.Columns.publishedAt.desc)
                .limit(limit)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
                .uniquedByStory()
        }
    }

    /// Ohne Suchbegriff: was nicht mehr aktuell ist, neueste zuerst. Mit Suchbegriff: alle Artikel über den
    /// Volltextindex (Präfixsuche auf allen Wörtern).
    public func observeArchive(matching query: String? = nil, now: @escaping @Sendable () -> Date = { .now }, limit: Int = 500) -> DatabaseObservation<[ArticleItem]> {
        let pattern = query.flatMap { FTS5Pattern(matchingAllPrefixesIn: $0) }
        return observe { db in
            var request = Article.all()
            if query?.isEmpty ?? true {
                request = request.filter(Article.Columns.expiresAt <= now())
            }
            if let pattern {
                let matches = SQLRequest<Int64>(
                    sql: "SELECT rowid FROM articleFTS WHERE articleFTS MATCH ?",
                    arguments: [pattern]
                )
                request = request.filter(matches.contains(Article.Columns.id))
            } else if query?.isEmpty == false {
                return []
            }
            return try request
                .select(Article.listColumns)
                .including(required: Article.source)
                .order(Article.Columns.publishedAt.desc)
                .limit(limit)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
        }
    }
}

extension AppDatabase {
    /// Hält die Datenbank schlank, ohne das Archiv zu verkleinern: Alle Artikel bleiben auffindbar, es fällt nur weg,
    /// was sich bei Bedarf neu berechnen oder laden lässt.
    /// - Embeddings älterer Artikel ohne Lese-Signal – Clustering und Briefing schauen nur wenige Tage zurück.
    /// - Volltexte aus dem Lesemodus, außer bei Gemerktem – beim Öffnen lädt der Reader sie neu.
    /// - Impressionen jenseits der Auswertungsfenster (Ranking und Hygiene: 30 Tage).
    public func trim(
        now: Date = .now,
        embeddingsAfter: TimeInterval = 30 * 86400,
        fullTextsAfter: TimeInterval = 180 * 86400,
        impressionsAfter: TimeInterval = 90 * 86400
    ) async throws {
        try await writer.write { db in
            _ = try Article
                .filter(Article.Columns.embedding != nil)
                .filter(Article.Columns.publishedAt < now.addingTimeInterval(-embeddingsAfter))
                .filter(!Self.signaled.contains(Article.Columns.id))
                .updateAll(db, Article.Columns.embedding.set(to: nil))
            _ = try Article
                .filter(Column("fullContent") != nil)
                .filter(Article.Columns.isSaved == false)
                .filter(Article.Columns.publishedAt < now.addingTimeInterval(-fullTextsAfter))
                .updateAll(db, Column("fullContent").set(to: nil), Article.Columns.fullTextFetchedAt.set(to: nil))
            _ = try Interaction
                .filter(Interaction.Columns.type == InteractionType.impression)
                .filter(Interaction.Columns.timestamp < now.addingTimeInterval(-impressionsAfter))
                .deleteAll(db)
        }
    }
}
