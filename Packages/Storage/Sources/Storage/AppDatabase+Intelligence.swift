import Foundation
import GRDB

/// Ein Artikel, der noch eingebettet werden muss.
public struct PendingEmbedding: Sendable, Hashable {
    public var articleID: Int64
    public var text: String
}

/// Eine Interaktion zusammen mit dem Vektor des betroffenen Artikels.
public struct EmbeddedInteraction: Sendable, Hashable {
    public var interaction: Interaction
    public var vector: [Float]
}

extension AppDatabase {
    // MARK: - Embeddings

    /// Artikel mit einem Lese-Signal (alles außer Impressionen) – die braucht das Interessenprofil.
    static let signaled = SQLRequest<Int64>(sql: "SELECT articleID FROM interaction WHERE type != 'impression'")

    /// Neueste Artikel ohne Embedding, die noch eine Rolle spielen: nicht abgelaufen, jünger als `since`
    /// oder mit einem Lese-Signal (auch aus dem Archiv), damit das Interessenprofil nichts verliert.
    /// Artikel mit Signal kommen zuerst – sonst wartet „Mehr davon“ hinter einem Schwung neuer Artikel.
    public func articlesNeedingEmbedding(since date: Date, now: Date = .now, limit: Int) async throws -> [PendingEmbedding] {
        try await writer.read { db in
            let signaled = Self.signaled.contains(Article.Columns.id)
            return try Article
                .filter(Article.Columns.embedding == nil)
                .filter(Article.Columns.publishedAt >= date || Article.Columns.expiresAt > now || signaled)
                .order(signaled.desc, Article.Columns.publishedAt.desc)
                .limit(limit)
                .fetchAll(db)
                .compactMap { article in article.id.map { PendingEmbedding(articleID: $0, text: article.embeddingText) } }
        }
    }

    public func saveEmbeddings(_ vectors: [Int64: [Float]]) async throws {
        try await writer.write { db in
            for (id, vector) in vectors {
                _ = try Article
                    .filter(id: id)
                    .updateAll(db, Article.Columns.embedding.set(to: EmbeddingCodec.encode(vector)))
            }
        }
    }

    /// Eingebettete Artikel ab `date`, neueste zuerst – für Clustering und den Korpus-Mittelwert.
    public func embeddedArticles(since date: Date, limit: Int = 2000) async throws -> [EmbeddedArticle] {
        try await writer.read { db in
            try Article
                .filter(Article.Columns.embedding != nil)
                .filter(Article.Columns.publishedAt >= date)
                .order(Article.Columns.publishedAt.desc)
                .limit(limit)
                .fetchAll(db)
                .compactMap(EmbeddedArticle.init)
        }
    }

    // MARK: - Cluster

    /// Wendet eine Clusterzuordnung an: `joins` hängt Artikel an bestehende Cluster,
    /// `newClusters` legt für jede Gruppe einen neuen Cluster an. Danach werden Quellenanzahl
    /// und Repräsentant (frühester Artikel) der betroffenen Cluster neu berechnet.
    public func applyClusters(joins: [Int64: Int64], newClusters: [[Int64]], now: Date = .now) async throws {
        try await writer.write { db in
            var affected = Set(joins.values)
            for (articleID, clusterID) in joins {
                _ = try Article.filter(id: articleID).updateAll(db, Article.Columns.clusterID.set(to: clusterID))
            }
            for members in newClusters where members.count > 1 {
                var cluster = Cluster(createdAt: now)
                try cluster.insert(db)
                guard let clusterID = cluster.id else { continue }
                _ = try Article.filter(ids: members).updateAll(db, Article.Columns.clusterID.set(to: clusterID))
                affected.insert(clusterID)
            }
            try Self.recount(clusters: affected, db)
        }
    }

    /// Berechnet Quellenanzahl und Repräsentant (frühester Artikel) neu. Cluster ohne Artikel fallen weg.
    static func recount(clusters clusterIDs: Set<Int64>, _ db: Database) throws {
        for clusterID in clusterIDs {
            let row = try Row.fetchOne(
                db,
                sql: """
                SELECT COUNT(DISTINCT sourceID) AS sources,
                       (SELECT id FROM article WHERE clusterID = :id ORDER BY publishedAt LIMIT 1) AS first
                FROM article WHERE clusterID = :id
                """,
                arguments: ["id": clusterID]
            )
            let sources: Int = row?["sources"] ?? 0
            if sources == 0 {
                _ = try Cluster.deleteOne(db, id: clusterID)
            } else {
                try db.execute(
                    sql: "UPDATE cluster SET sourceCount = ?, representativeArticleID = ? WHERE id = ?",
                    arguments: [sources, row?["first"], clusterID]
                )
            }
        }
    }

    /// Alle Artikel der angegebenen Geschichten, je Cluster nach Erscheinen sortiert – für „Auch bei …“ im Briefing.
    public func clusterMembers(_ clusterIDs: Set<Int64>) async throws -> [Int64: [ArticleItem]] {
        guard !clusterIDs.isEmpty else { return [:] }
        return try await writer.read { db in
            let items = try Article
                .filter(clusterIDs.contains(Article.Columns.clusterID))
                .select(Article.listColumns)
                .including(required: Article.source)
                .order(Article.Columns.publishedAt)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
            return Dictionary(grouping: items) { $0.article.clusterID ?? 0 }
        }
    }

    /// Andere Artikel derselben Geschichte, für „Auch berichtet von“.
    public func clusterSiblings(of articleID: Int64) async throws -> [ArticleItem] {
        try await writer.read { db in
            guard let clusterID = try Article.fetchOne(db, id: articleID)?.clusterID else { return [] }
            return try Article
                .filter(Article.Columns.clusterID == clusterID)
                .filter(Article.Columns.id != articleID)
                .select(Article.listColumns)
                .including(required: Article.source)
                .order(Article.Columns.publishedAt)
                .asRequest(of: ArticleItem.self)
                .fetchAll(db)
        }
    }

    /// Anzahl Quellen je Cluster.
    public func clusterSourceCounts(_ clusterIDs: Set<Int64>) async throws -> [Int64: Int] {
        guard !clusterIDs.isEmpty else { return [:] }
        return try await writer.read { db in
            let clusters = try Cluster.filter(ids: clusterIDs).fetchAll(db)
            return Dictionary(uniqueKeysWithValues: clusters.compactMap { cluster in
                cluster.id.map { ($0, cluster.sourceCount) }
            })
        }
    }

    // MARK: - Interessenprofil

    public func interestProfile() async throws -> InterestProfile? {
        try await writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM interestProfile WHERE id = 1") else { return nil }
            return InterestProfile(
                vector: EmbeddingCodec.decode(row["vector"]),
                lastInteractionID: row["lastInteractionID"],
                updatedAt: row["updatedAt"]
            )
        }
    }

    public func saveInterestProfile(_ profile: InterestProfile) async throws {
        try await writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO interestProfile (id, vector, lastInteractionID, updatedAt) VALUES (1, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET vector = excluded.vector,
                  lastInteractionID = excluded.lastInteractionID, updatedAt = excluded.updatedAt
                """,
                arguments: [EmbeddingCodec.encode(profile.vector), profile.lastInteractionID, profile.updatedAt]
            )
        }
    }

    /// Die neueste Interaktion auf diesem Gerät (0 = noch keine).
    public func latestInteractionID() async throws -> Int64 {
        try await writer.read { db in try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM interaction") ?? 0 }
    }

    /// Interaktionen nach `id` mit Signalwert fürs Profil, deren Artikel bereits ein Embedding haben.
    /// Interaktionen auf noch nicht eingebettete Artikel bleiben liegen und werden später verarbeitet.
    public func profileInteractions(after id: Int64, types: [InteractionType]) async throws -> (items: [EmbeddedInteraction], pendingFrom: Int64?) {
        try await writer.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT interaction.*, article.embedding AS vector
                FROM interaction JOIN article ON article.id = interaction.articleID
                WHERE interaction.id > ? AND interaction.type IN (\(types.map { _ in "?" }.joined(separator: ",")))
                ORDER BY interaction.id
                """,
                arguments: StatementArguments([id] + types.map(\.rawValue))
            )
            var items: [EmbeddedInteraction] = []
            for row in rows {
                guard let data = row["vector"] as Data? else {
                    // Ab hier noch nicht verarbeitbar; der Rest wartet auf das Embedding.
                    return (items, row["id"])
                }
                items.append(EmbeddedInteraction(interaction: try Interaction(row: row), vector: EmbeddingCodec.decode(data)))
            }
            return (items, nil)
        }
    }

    public func replaceInterestSeeds(_ seeds: [InterestSeed]) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM interestSeed")
            for seed in seeds {
                try db.execute(
                    sql: "INSERT INTO interestSeed (id, title, vector) VALUES (?, ?, ?)",
                    arguments: [seed.id, seed.title, EmbeddingCodec.encode(seed.vector)]
                )
            }
        }
    }

    public func interestSeeds() async throws -> [InterestSeed] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM interestSeed ORDER BY id").map { row in
                InterestSeed(id: row["id"], title: row["title"], vector: EmbeddingCodec.decode(row["vector"]))
            }
        }
    }
}

extension EmbeddedArticle {
    init?(_ article: Article) {
        guard let id = article.id, let data = article.embedding else { return nil }
        self.init(
            id: id,
            sourceID: article.sourceID,
            title: article.title,
            excerpt: article.excerpt,
            publishedAt: article.publishedAt,
            clusterID: article.clusterID,
            vector: EmbeddingCodec.decode(data)
        )
    }
}
