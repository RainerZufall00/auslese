import Foundation
import GRDB

public struct Interaction: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64?
    public var articleID: Int64
    /// Denormalisiert, damit Auswertungen pro Quelle ohne Join auskommen.
    public var sourceID: Int64
    public var type: InteractionType
    public var dwellSeconds: Double?
    public var timestamp: Date

    public init(
        id: Int64? = nil,
        articleID: Int64,
        sourceID: Int64,
        type: InteractionType,
        dwellSeconds: Double? = nil,
        timestamp: Date = .now
    ) {
        self.id = id
        self.articleID = articleID
        self.sourceID = sourceID
        self.type = type
        self.dwellSeconds = dwellSeconds
        self.timestamp = timestamp
    }
}

extension Interaction: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "interaction"

    public enum Columns {
        public static let articleID = Column(CodingKeys.articleID)
        public static let sourceID = Column(CodingKeys.sourceID)
        public static let type = Column(CodingKeys.type)
        public static let timestamp = Column(CodingKeys.timestamp)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
