import Foundation
import GRDB

/// Ein Platz im zuletzt berechneten Briefing.
public struct BriefingEntry: Codable, Sendable, Hashable {
    public var section: BriefingSection
    public var position: Int
    public var articleID: Int64
    public var generatedAt: Date
    /// „Warum sehe ich das?“ – Art und Wert der Begründung (z. B. `matchesInterest` / „Self-Hosting“).
    public var reasonKind: String?
    public var reasonValue: String?
    /// Anzahl Quellen im Cluster, für den Hinweis „+N Quellen“.
    public var clusterSize: Int

    public init(
        section: BriefingSection,
        position: Int,
        articleID: Int64,
        generatedAt: Date,
        reasonKind: String? = nil,
        reasonValue: String? = nil,
        clusterSize: Int = 1
    ) {
        self.section = section
        self.position = position
        self.articleID = articleID
        self.generatedAt = generatedAt
        self.reasonKind = reasonKind
        self.reasonValue = reasonValue
        self.clusterSize = clusterSize
    }
}

extension BriefingEntry: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "briefingEntry"
    static let article = belongsTo(Article.self)

    public enum Columns {
        public static let section = Column(CodingKeys.section)
        public static let position = Column(CodingKeys.position)
    }
}

public struct BriefingItem: Decodable, FetchableRecord, Sendable, Hashable, Identifiable {
    public var briefingEntry: BriefingEntry
    public var article: Article
    public var source: Source

    public var id: Int64 { briefingEntry.articleID }
    public var section: BriefingSection { briefingEntry.section }
}

/// Das gespeicherte Briefing, gruppiert nach Bereichen.
public struct Briefing: Sendable, Hashable {
    public var generatedAt: Date?
    public var topStories: [BriefingItem]
    /// „Vor Ort“ – nur während einer Reise.
    public var travel: [BriefingItem]
    public var forYou: [BriefingItem]
    public var more: [BriefingItem]

    public init(generatedAt: Date?, topStories: [BriefingItem], travel: [BriefingItem] = [], forYou: [BriefingItem], more: [BriefingItem]) {
        self.generatedAt = generatedAt
        self.topStories = topStories
        self.travel = travel
        self.forYou = forYou
        self.more = more
    }

    public static let empty = Briefing(generatedAt: nil, topStories: [], forYou: [], more: [])

    public var isEmpty: Bool { topStories.isEmpty && travel.isEmpty && forYou.isEmpty && more.isEmpty }
}
