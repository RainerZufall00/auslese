import Foundation
import GRDB

public struct HygieneSuggestion: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64?
    public var sourceID: Int64
    public var kind: HygieneKind
    public var createdAt: Date
    public var resolvedAt: Date?
    public var resolution: HygieneResolution?

    public init(
        id: Int64? = nil,
        sourceID: Int64,
        kind: HygieneKind,
        createdAt: Date = .now,
        resolvedAt: Date? = nil,
        resolution: HygieneResolution? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.kind = kind
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
        self.resolution = resolution
    }
}

extension HygieneSuggestion: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "hygieneSuggestion"
    static let source = belongsTo(Source.self)

    public enum Columns {
        public static let sourceID = Column(CodingKeys.sourceID)
        public static let kind = Column(CodingKeys.kind)
        public static let createdAt = Column(CodingKeys.createdAt)
        public static let resolvedAt = Column(CodingKeys.resolvedAt)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct HygieneSuggestionItem: Decodable, FetchableRecord, Sendable, Hashable, Identifiable {
    public var hygieneSuggestion: HygieneSuggestion
    public var source: Source

    public var id: Int64 { hygieneSuggestion.id ?? 0 }
}

/// Einfache Zähler pro Quelle für die Hygiene-Auswertung.
public struct SourceStats: Sendable, Hashable {
    public var source: Source
    public var impressions: Int
    public var opens: Int
    public var articles: Int
    /// Öffnungen im Zeitraum davor (für „stark abgesunken“).
    public var previousOpens: Int

    public init(source: Source, impressions: Int, opens: Int, articles: Int, previousOpens: Int) {
        self.source = source
        self.impressions = impressions
        self.opens = opens
        self.articles = articles
        self.previousOpens = previousOpens
    }
}
