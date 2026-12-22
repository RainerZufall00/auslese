import Foundation
import GRDB

/// Warum der Lesemodus keinen Volltext fand – für einen genauen Hinweis im Reader.
public enum FullTextFailure: String, Codable, Sendable, Hashable {
    /// Die Seite sperrt automatische Abrufe (HTTP-Fehler wie 403).
    case blocked
    /// Die Seite leitet auf eine Cookie-Einwilligung um.
    case consent
    /// Kurzmeldung: Auch die Seite hat nicht mehr Text als der Feed.
    case short
    /// Seite geladen, aber kein Artikeltext darin (Video, Ticker, Galerie, Anriss hinter der Bezahlschranke).
    case unreadable
    /// Kein Netz oder der Server ist gerade gestört – beim nächsten Öffnen wird es noch einmal versucht.
    case offline
}

public struct Article: Codable, Sendable, Hashable, Identifiable {
    public var id: Int64?
    public var sourceID: Int64
    /// Eindeutig pro Quelle (GUID, sonst URL).
    public var guid: String
    public var url: URL?
    public var title: String
    public var author: String?
    /// Reiner Text, gekürzt – für Listen und Volltextsuche.
    public var excerpt: String?
    /// HTML aus dem Feed.
    public var content: String?
    public var imageURL: URL?
    public var wordCount: Int
    public var publishedAt: Date
    public var fetchedAt: Date
    /// Danach altert der Artikel still ins Archiv.
    public var expiresAt: Date
    public var readAt: Date?
    public var isSaved: Bool
    /// Rohes Satz-Embedding (Float32), siehe `EmbeddingCodec`.
    public var embedding: Data?
    public var clusterID: Int64?
    /// Anzeige, Sponsoring oder Deal-Beitrag – kommt nie ins Briefing.
    public var isSponsored: Bool
    /// Nur mit Abo lesbar (aus dem Feed oder von der Artikelseite erkannt).
    public var isPaywalled: Bool
    /// Wann die Artikelseite nach einer Bezahlschranke gefragt wurde und geantwortet hat.
    public var paywallCheckedAt: Date?
    /// Volltext aus dem Lesemodus, falls der Feed nur einen Anriss liefert.
    public var fullContent: String?
    /// Wann der Lesemodus es versucht hat – auch bei Misserfolg, damit es nicht ständig neu versucht wird.
    public var fullTextFetchedAt: Date?
    /// Warum der Lesemodus scheiterte; `nil` bei Erfolg (und bei Artikeln von vor Build 2612).
    public var fullTextFailure: FullTextFailure?
    /// Kein eigener Artikel, sondern eine Sendung, ein Video oder eine Ticker-Übersicht – kommt nicht ins Briefing.
    public var isNonArticle: Bool
    /// Welt, Sport oder Unterhaltung laut Rubrik des Feeds – zählt nicht für „Das Wichtigste vor Ort“.
    public var isNotLocalNews: Bool
    /// Sport oder Unterhaltung laut Rubrik – auch aus den Quellen zu Hause nichts für „Das Wichtigste vor Ort“.
    public var isSoftNews: Bool
    /// „Kurz gesagt“ – vom On-Device-Modell erzeugt.
    public var summary: String?
    /// Wann eine Zusammenfassung versucht wurde – auch bei Misserfolg, damit es nicht ständig neu versucht wird.
    public var summaryAttemptedAt: Date?
    /// Position im Feed beim letzten Abruf (0 = ganz oben), `nil`, wenn er nicht mehr darin steht. Bei redaktionell
    /// sortierten Feeds (`Source.isEditorial`) zeigt sie, was die Redaktion gerade für wichtig hält.
    public var feedRank: Int?

    public init(
        id: Int64? = nil,
        sourceID: Int64,
        guid: String,
        url: URL? = nil,
        title: String,
        author: String? = nil,
        excerpt: String? = nil,
        content: String? = nil,
        imageURL: URL? = nil,
        wordCount: Int = 0,
        publishedAt: Date,
        fetchedAt: Date = .now,
        expiresAt: Date,
        readAt: Date? = nil,
        isSaved: Bool = false,
        embedding: Data? = nil,
        clusterID: Int64? = nil,
        isSponsored: Bool = false,
        isPaywalled: Bool = false,
        paywallCheckedAt: Date? = nil,
        fullContent: String? = nil,
        fullTextFetchedAt: Date? = nil,
        isNonArticle: Bool = false,
        isNotLocalNews: Bool = false,
        isSoftNews: Bool = false,
        summary: String? = nil,
        summaryAttemptedAt: Date? = nil,
        feedRank: Int? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.guid = guid
        self.url = url
        self.title = title
        self.author = author
        self.excerpt = excerpt
        self.content = content
        self.imageURL = imageURL
        self.wordCount = wordCount
        self.publishedAt = publishedAt
        self.fetchedAt = fetchedAt
        self.expiresAt = expiresAt
        self.readAt = readAt
        self.isSaved = isSaved
        self.embedding = embedding
        self.clusterID = clusterID
        self.isSponsored = isSponsored
        self.isPaywalled = isPaywalled
        self.paywallCheckedAt = paywallCheckedAt
        self.fullContent = fullContent
        self.fullTextFetchedAt = fullTextFetchedAt
        self.fullTextFailure = nil
        self.isNonArticle = isNonArticle
        self.isNotLocalNews = isNotLocalNews
        self.isSoftNews = isSoftNews
        self.summary = summary
        self.summaryAttemptedAt = summaryAttemptedAt
        self.feedRank = feedRank
    }

    /// Bis zu dieser Textlänge kann ein Eintrag als „kein eigener Artikel“ gelten.
    public static let nonArticleMaxWords = 30

    /// Der beste verfügbare Inhalt für den Reader.
    public var readableContent: String? { fullContent ?? content }

    public var isRead: Bool { readAt != nil }

    /// Bezahlartikel ohne eigenes Abo – so wird er gekennzeichnet (Schloss, Hinweis im Reader, Widget).
    public func isLocked(in source: Source) -> Bool {
        isPaywalled && !source.hasSubscription
    }

    /// Der Text, aus dem das Embedding berechnet wird.
    public var embeddingText: String {
        [title, excerpt.map { String($0.prefix(300)) }].compactMap { $0 }.joined(separator: ". ")
    }
}

extension Article: FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "article"
    public static let source = belongsTo(Source.self)

    public enum Columns {
        public static let id = Column(CodingKeys.id)
        public static let sourceID = Column(CodingKeys.sourceID)
        public static let guid = Column(CodingKeys.guid)
        public static let url = Column(CodingKeys.url)
        public static let publishedAt = Column(CodingKeys.publishedAt)
        public static let expiresAt = Column(CodingKeys.expiresAt)
        public static let readAt = Column(CodingKeys.readAt)
        public static let isSaved = Column(CodingKeys.isSaved)
        public static let embedding = Column(CodingKeys.embedding)
        public static let clusterID = Column(CodingKeys.clusterID)
        public static let isSponsored = Column(CodingKeys.isSponsored)
        public static let isPaywalled = Column(CodingKeys.isPaywalled)
        public static let paywallCheckedAt = Column(CodingKeys.paywallCheckedAt)
        public static let fullTextFetchedAt = Column(CodingKeys.fullTextFetchedAt)
        public static let isNonArticle = Column(CodingKeys.isNonArticle)
        public static let title = Column(CodingKeys.title)
        public static let feedRank = Column(CodingKeys.feedRank)
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

extension Article {
    /// Alle Spalten außer den großen (Feed-HTML, Volltext, Embedding, Zusammenfassung). Listen laden sich bei jeder
    /// Änderung neu – ohne diese Spalten bleibt das schnell. Die fehlenden Felder sind dann `nil`, solche Artikel
    /// also nie zurückschreiben.
    public static let listColumns: [Column] = [
        "id", "sourceID", "guid", "url", "title", "author", "excerpt", "imageURL", "wordCount", "publishedAt",
        "fetchedAt", "expiresAt", "readAt", "isSaved", "clusterID", "isSponsored", "isPaywalled", "fullTextFetchedAt",
        "isNonArticle", "isNotLocalNews", "isSoftNews", "summaryAttemptedAt",
    ].map { Column($0) }

    /// Dieselbe Seite, auch wenn sie in mehreren Feeds steckt (tagesschau und tagesschau Wirtschaft) –
    /// ohne `www.`, Parameter und Anker.
    public var storyKey: String {
        guard let url, let host = url.host()?.lowercased() else { return "guid:\(sourceID):\(guid)" }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        var path = url.path()
        if path.hasSuffix("/") { path.removeLast() }
        return domain + path
    }
}

extension Array where Element == ArticleItem {
    /// Jede Seite nur einmal, an der Stelle ihres ersten Auftretens – bevorzugt von einer Überblicksquelle.
    public func uniquedByStory() -> [ArticleItem] {
        var index: [String: Int] = [:]
        var result: [ArticleItem] = []
        for item in self {
            let key = item.article.storyKey
            if let existing = index[key] {
                if result[existing].source.role != .overview, item.source.role == .overview {
                    result[existing] = item
                }
            } else {
                index[key] = result.count
                result.append(item)
            }
        }
        return result
    }
}

/// Ein Artikel zusammen mit seiner Quelle, wie ihn Listen anzeigen.
public struct ArticleItem: Decodable, FetchableRecord, Sendable, Hashable, Identifiable {
    public var article: Article
    public var source: Source

    public var id: Int64 { article.id ?? 0 }
}
