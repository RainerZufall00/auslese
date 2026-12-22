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

    /// - Throws: den Verbindungsfehler, wenn das Gerät offline ist und keine einzige Quelle geantwortet hat.
    public func refresh(store: @escaping @Sendable ([FetchedArticle]) async throws -> Void) async throws {
        let sources = try await database.sources()
        try await withThrowingTaskGroup(of: URLError?.self) { group in
            var offline: [URLError] = []
            var pending = sources[...]
            func startNext() {
                guard let source = pending.popFirst() else { return }
                group.addTask { try await refresh(source, store: store) }
            }
            for _ in 0..<maxConcurrentFetches { startNext() }
            while let result = try await group.next() {
                if let result { offline.append(result) }
                startNext()
            }
            if let error = offline.first, offline.count == sources.count { throw error }
        }
    }

    /// Das Gerät selbst hat keine Verbindung (Flugmodus, mobile Daten aus) – daran ist keine Quelle schuld.
    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    ]

    /// Ruft eine Quelle ab, speichert ihre Artikel und schreibt erst dann ihren Status fort.
    /// Abruffehler einzelner Quellen brechen den Refresh nicht ab, Speicherfehler schon.
    /// - Returns: den Fehler, wenn das Gerät offline ist – die Quelle bleibt dann unverändert.
    private func refresh(_ source: Source, store: @Sendable ([FetchedArticle]) async throws -> Void) async throws -> URLError? {
        guard source.id != nil else { return nil }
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
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where Self.offlineCodes.contains(error.code) {
            return error
        } catch {
            SourceFetchState.applyFailure(error, to: &updated)
        }
        if !articles.isEmpty { try await store(articles) }
        try await database.updateFetchState(of: updated)
        return nil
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
