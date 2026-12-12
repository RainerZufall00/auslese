import Foundation
import GRDB

public struct Source: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64?
    public var feedURL: URL
    public var siteURL: URL?
    public var title: String
    public var role: SourceRole
    /// Aus der Posting-Frequenz geschätzt.
    public var velocity: Velocity
    /// Manuelle Überschreibung durch den Nutzer.
    public var velocityOverride: Velocity?
    public var mode: SourceMode
    public var etag: String?
    public var lastModified: String?
    public var lastFetchedAt: Date?
    public var lastNewArticleAt: Date?
    public var health: SourceHealth
    public var lastError: String?
    public var consecutiveFailures: Int
    public var failingSince: Date?
    public var createdAt: Date
    /// Der Nutzer hat hier ein Abo – Bezahlartikel dieser Quelle gelten als lesbar.
    public var hasSubscription: Bool
    /// Thema der Quelle (ID einer Katalog-Kategorie, `regional` für Lokales), `nil` = ohne Thema.
    public var category: String?
    /// Bezahlartikel dieser Quelle trotzdem zeigen, auch wenn sie sonst ausgeblendet werden (gekennzeichnet).
    public var showsPaywalled: Bool
    /// Der Feed ist wie eine Startseite nach Wichtigkeit sortiert, nicht nach Zeit – beim letzten Abruf erkannt
    /// (`FeedOrder.isEditorial`). Dann zählt die Position eines Artikels (`Article.feedRank`) für „Das Wichtigste“.
    public var isEditorial: Bool

    public init(
        id: Int64? = nil,
        feedURL: URL,
        siteURL: URL? = nil,
        title: String,
        role: SourceRole = .interest,
        velocity: Velocity = .article,
        velocityOverride: Velocity? = nil,
        mode: SourceMode = .normal,
        etag: String? = nil,
        lastModified: String? = nil,
        lastFetchedAt: Date? = nil,
        lastNewArticleAt: Date? = nil,
        health: SourceHealth = .healthy,
        lastError: String? = nil,
        consecutiveFailures: Int = 0,
        failingSince: Date? = nil,
        createdAt: Date = .now,
        hasSubscription: Bool = false,
        category: String? = nil,
        showsPaywalled: Bool = false,
        isEditorial: Bool = false
    ) {
        self.id = id
        self.feedURL = feedURL
        self.siteURL = siteURL
        self.title = title
        self.role = role
        self.velocity = velocity
        self.velocityOverride = velocityOverride
        self.mode = mode
        self.etag = etag
        self.lastModified = lastModified
        self.lastFetchedAt = lastFetchedAt
        self.lastNewArticleAt = lastNewArticleAt
        self.health = health
        self.lastError = lastError
        self.consecutiveFailures = consecutiveFailures
        self.failingSince = failingSince
        self.createdAt = createdAt
        self.hasSubscription = hasSubscription
        self.category = category
        self.showsPaywalled = showsPaywalled
        self.isEditorial = isEditorial
    }

    /// Bezahlartikel dieser Quelle werden nie ausgeblendet – mit Abo oder weil der Nutzer sie sehen will.
    public var allowsPaywalled: Bool { hasSubscription || showsPaywalled }

    /// Der Verlag hinter der Quelle, erkannt an der Domain: „tagesschau“ und „tagesschau Wirtschaft“ sind eine Stimme.
    public var publisher: String {
        let host = (siteURL ?? feedURL).host()?.lowercased() ?? feedURL.absoluteString
        let labels = host.split(separator: ".")
        let suffix = labels.suffix(2).joined(separator: ".")
        let keep = Self.twoPartSuffixes.contains(suffix) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    private static let twoPartSuffixes: Set = ["co.uk", "org.uk", "ac.uk", "com.au", "net.au", "org.au", "co.nz", "co.at", "or.at"]

    /// Die tatsächlich verwendete Velocity.
    public var effectiveVelocity: Velocity { velocityOverride ?? velocity }
}

extension Source: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "source"
    public static let articles = hasMany(Article.self)

    public enum Columns {
        public static let id = Column(CodingKeys.id)
        public static let feedURL = Column(CodingKeys.feedURL)
        public static let title = Column(CodingKeys.title)
        public static let role = Column(CodingKeys.role)
        public static let category = Column(CodingKeys.category)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
