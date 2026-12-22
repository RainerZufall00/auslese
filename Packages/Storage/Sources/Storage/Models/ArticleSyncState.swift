import CryptoKit
import Foundation
import GRDB

/// Gemerkt und gelesen – der Teil eines Artikels, der zwischen den eigenen Geräten abgeglichen wird.
///
/// Jedes Gerät holt seine Feeds selbst, die Artikel-IDs unterscheiden sich also. Verbunden wird über `key`,
/// der sich aus URL bzw. GUID ergibt und auf allen Geräten gleich ist. Titel und Quelle reisen mit, damit ein
/// gemerkter Artikel auch auf einem Gerät erscheint, das ihn (noch) nicht aus dem Feed kennt.
public struct ArticleSyncState: Codable, Sendable, Hashable, Identifiable {
    /// SHA-256 der Artikel-Identität – zugleich der Name des Datensatzes in iCloud.
    public var key: String
    public var url: URL?
    public var guid: String
    public var feedURL: URL
    public var title: String
    public var sourceTitle: String
    public var publishedAt: Date
    public var imageURL: URL?
    public var isSaved: Bool
    /// Wann „Gemerkt“ zuletzt geändert wurde – bei Konflikten gewinnt die neuere Änderung.
    public var savedChangedAt: Date?
    /// Gelesen bleibt gelesen: Beim Zusammenführen zählt der früheste Zeitpunkt.
    public var readAt: Date?
    /// Systemfelder des zuletzt bekannten iCloud-Datensatzes (Änderungskennung), von CloudKit kodiert.
    public var systemFields: Data?

    public var id: String { key }

    public init(
        url: URL?,
        guid: String,
        feedURL: URL,
        title: String,
        sourceTitle: String,
        publishedAt: Date,
        imageURL: URL? = nil,
        isSaved: Bool = false,
        savedChangedAt: Date? = nil,
        readAt: Date? = nil,
        systemFields: Data? = nil
    ) {
        self.key = Self.key(url: url, guid: guid)
        self.url = url
        self.guid = guid
        self.feedURL = feedURL
        self.title = title
        self.sourceTitle = sourceTitle
        self.publishedAt = publishedAt
        self.imageURL = imageURL
        self.isSaved = isSaved
        self.savedChangedAt = savedChangedAt
        self.readAt = readAt
        self.systemFields = systemFields
    }

    /// Die URL identifiziert einen Artikel quellenübergreifend; ohne URL die GUID aus dem Feed.
    public static func key(url: URL?, guid: String) -> String {
        let identity = url.map { "url:" + $0.absoluteString } ?? "guid:" + guid
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func key(for article: Article) -> String {
        key(url: article.url, guid: article.guid)
    }

    /// Führt zwei Stände desselben Artikels zusammen: „Gemerkt“ nach der neueren Änderung – ist keine neuer, gewinnt
    /// „gemerkt“ –, „gelesen“ zum frühesten Zeitpunkt. Titel und Systemfelder kommen von `self`.
    public func merged(with other: ArticleSyncState) -> ArticleSyncState {
        var result = self
        if (other.savedChangedAt ?? .distantPast) > (savedChangedAt ?? .distantPast) {
            result.isSaved = other.isSaved
            result.savedChangedAt = other.savedChangedAt
        } else if other.savedChangedAt == savedChangedAt {
            result.isSaved = isSaved || other.isSaved
        }
        result.readAt = [readAt, other.readAt].compactMap { $0 }.min()
        return result
    }

    /// Gleicher Inhalt, abgesehen von Metadaten wie den Systemfeldern.
    public func hasSameState(as other: ArticleSyncState) -> Bool {
        isSaved == other.isSaved && savedChangedAt == other.savedChangedAt && readAt == other.readAt
    }
}

extension ArticleSyncState: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "articleSyncState"

    public enum Columns {
        public static let key = Column(CodingKeys.key)
        public static let isSaved = Column(CodingKeys.isSaved)
        public static let readAt = Column(CodingKeys.readAt)
        public static let savedChangedAt = Column(CodingKeys.savedChangedAt)
        public static let systemFields = Column(CodingKeys.systemFields)
    }
}
