import Foundation
import GRDB

/// Mehrere Artikel verschiedener Quellen über dieselbe Geschichte.
public struct Cluster: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64?
    public var representativeArticleID: Int64?
    /// Anzahl verschiedener Quellen – Maß für die Wichtigkeit.
    public var sourceCount: Int
    public var createdAt: Date

    public init(id: Int64? = nil, representativeArticleID: Int64? = nil, sourceCount: Int = 1, createdAt: Date = .now) {
        self.id = id
        self.representativeArticleID = representativeArticleID
        self.sourceCount = sourceCount
        self.createdAt = createdAt
    }
}

extension Cluster: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "cluster"

    public enum Columns {
        public static let id = Column(CodingKeys.id)
        public static let sourceCount = Column(CodingKeys.sourceCount)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

/// Speichert Vektoren kompakt als Float32-Blob.
public enum EmbeddingCodec {
    public static func encode(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    public static func decode(_ data: Data) -> [Float] {
        // Kopieren statt Umdeuten: Blobs aus SQLite sind nicht zwingend für Float ausgerichtet.
        var vector = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.stride)
        _ = vector.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return vector
    }
}

/// Artikel mit Vektor – Eingabe für Clustering und Interessenprofil.
public struct EmbeddedArticle: Sendable, Hashable {
    public var id: Int64
    public var sourceID: Int64
    public var title: String
    public var excerpt: String?
    public var publishedAt: Date
    public var clusterID: Int64?
    public var vector: [Float]

    public init(id: Int64, sourceID: Int64, title: String, excerpt: String?, publishedAt: Date, clusterID: Int64?, vector: [Float]) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.excerpt = excerpt
        self.publishedAt = publishedAt
        self.clusterID = clusterID
        self.vector = vector
    }
}

/// Das Interessenprofil: gleitender Mittelwert der Embeddings gelesener Artikel.
public struct InterestProfile: Sendable, Hashable {
    public var vector: [Float]
    /// Bis zu dieser Interaktion ist das Profil fortgeschrieben (inkrementell).
    public var lastInteractionID: Int64
    public var updatedAt: Date

    public init(vector: [Float], lastInteractionID: Int64, updatedAt: Date) {
        self.vector = vector
        self.lastInteractionID = lastInteractionID
        self.updatedAt = updatedAt
    }
}

/// Embedding einer im Onboarding gewählten Interessen-Kachel – Kaltstart und Begründungen.
public struct InterestSeed: Sendable, Hashable {
    public var id: String
    public var title: String
    public var vector: [Float]

    public init(id: String, title: String, vector: [Float]) {
        self.id = id
        self.title = title
        self.vector = vector
    }
}
