import Foundation
import Storage

/// Ein frisch abgerufener Artikel, noch nicht gespeichert.
public struct FetchedArticle: Sendable, Hashable {
    public var sourceID: Int64
    public var guid: String
    public var url: URL?
    public var title: String
    public var author: String?
    public var contentHTML: String?
    public var excerpt: String?
    public var imageURL: URL?
    public var publishedAt: Date?
    public var wordCount: Int
    public var flags: ContentFlags

    public init(sourceID: Int64, item: ParsedItem) {
        self.sourceID = sourceID
        self.guid = item.guid
        self.url = item.url
        self.title = item.title
        self.author = item.author
        self.contentHTML = item.contentHTML
        self.excerpt = item.excerpt
        self.imageURL = item.imageURL
        self.publishedAt = item.publishedAt
        self.wordCount = item.wordCount
        self.flags = item.flags
    }
}

/// Alle Artikelquellen stecken hinter diesem Protokoll.
/// Phase 1: `LocalProvider`. Später optional FreshRSS oder Miniflux.
public protocol FeedProvider: Sendable {
    /// Holt neue Artikel aller Quellen.
    func refresh() async throws -> [FetchedArticle]
    func subscribe(to url: URL, title: String?, role: SourceRole) async throws -> Source
    func unsubscribe(_ source: Source) async throws
    func markRead(_ articleIDs: [Int64]) async throws
}
