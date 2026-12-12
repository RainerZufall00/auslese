import Foundation
import Storage

/// Die App fragt jeden Feed selbst ab – parallel und mit Conditional GET.
public struct LocalProvider: FeedProvider {
    private let database: AppDatabase
    private let fetcher: FeedFetcher
    private let maxConcurrentFetches: Int

    public init(database: AppDatabase, http: any HTTPClient = URLSessionHTTPClient(), maxConcurrentFetches: Int = 12) {
        self.database = database
        self.fetcher = FeedFetcher(http: http)
        self.maxConcurrentFetches = maxConcurrentFetches
    }

    public func refresh(store: @escaping @Sendable ([FetchedArticle]) async throws -> Void) async throws {
        let sources = try await database.sources()
        try await withThrowingTaskGroup(of: Void.self) { group in
            var pending = sources[...]
            func startNext() {
                guard let source = pending.popFirst() else { return }
                group.addTask { try await refresh(source, store: store) }
            }
            for _ in 0..<maxConcurrentFetches { startNext() }
            while try await group.next() != nil {
                startNext()
            }
        }
    }

    /// Ruft eine Quelle ab, speichert ihre Artikel und schreibt erst dann ihren Status fort.
    /// Abruffehler einzelner Quellen brechen den Refresh nicht ab, Speicherfehler schon.
    private func refresh(_ source: Source, store: @Sendable ([FetchedArticle]) async throws -> Void) async throws {
        guard source.id != nil else { return }
        var updated = source
        var articles: [FetchedArticle] = []
        do {
            let outcome = try await fetcher.fetch(source.feedURL, etag: source.etag, lastModified: source.lastModified)
            SourceFetchState.applySuccess(outcome, to: &updated)
            if case let .updated(feed, _, _) = outcome, let sourceID = source.id {
                articles = feed.items.enumerated().map { FetchedArticle(sourceID: sourceID, item: $1, position: $0) }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            SourceFetchState.applyFailure(error, to: &updated)
        }
        if !articles.isEmpty { try await store(articles) }
        try await database.updateFetchState(of: updated)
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
