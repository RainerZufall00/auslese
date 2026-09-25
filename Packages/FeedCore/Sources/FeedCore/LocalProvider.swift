import Foundation
import Storage

/// Die App fragt jeden Feed selbst ab – parallel und mit Conditional GET.
public struct LocalProvider: FeedProvider {
    private let database: AppDatabase
    private let fetcher: FeedFetcher
    private let maxConcurrentFetches: Int

    public init(database: AppDatabase, http: any HTTPClient = URLSessionHTTPClient(), maxConcurrentFetches: Int = 6) {
        self.database = database
        self.fetcher = FeedFetcher(http: http)
        self.maxConcurrentFetches = maxConcurrentFetches
    }

    public func refresh() async throws -> [FetchedArticle] {
        let sources = try await database.sources()
        var articles: [FetchedArticle] = []

        try await withThrowingTaskGroup(of: [FetchedArticle].self) { group in
            var pending = sources[...]
            func startNext() {
                guard let source = pending.popFirst() else { return }
                group.addTask { try await refresh(source) }
            }
            for _ in 0..<maxConcurrentFetches { startNext() }
            while let fetched = try await group.next() {
                articles += fetched
                startNext()
            }
        }
        return articles
    }

    /// Ruft eine Quelle ab und schreibt ihren Status fort. Fehler einzelner Quellen brechen den Refresh nicht ab.
    private func refresh(_ source: Source) async throws -> [FetchedArticle] {
        guard let sourceID = source.id else { return [] }
        var updated = source
        var articles: [FetchedArticle] = []
        do {
            let outcome = try await fetcher.fetch(source.feedURL, etag: source.etag, lastModified: source.lastModified)
            SourceFetchState.applySuccess(outcome, to: &updated)
            if case let .updated(feed, _, _) = outcome {
                articles = feed.items.map { FetchedArticle(sourceID: sourceID, item: $0) }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            SourceFetchState.applyFailure(error, to: &updated)
        }
        try await database.updateFetchState(of: updated)
        return articles
    }

    public func subscribe(to url: URL, title: String?, role: SourceRole) async throws -> Source {
        var resolvedTitle = title
        var siteURL: URL?
        if resolvedTitle == nil {
            if case let .updated(feed, _, _) = try await fetcher.fetch(url) {
                resolvedTitle = feed.title
                siteURL = feed.siteURL
            }
        }
        return try await database.insertSource(Source(
            feedURL: url,
            siteURL: siteURL,
            title: resolvedTitle ?? url.host() ?? url.absoluteString,
            role: role
        ))
    }

    public func unsubscribe(_ source: Source) async throws {
        guard let id = source.id else { return }
        try await database.deleteSource(id: id)
    }

    public func markRead(_ articleIDs: [Int64]) async throws {
        try await database.markRead(articleIDs)
    }
}
