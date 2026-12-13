import FeedCore
import Foundation
import Intelligence
import Storage

/// Lesen: Impressionen, Öffnen und Schließen, Merken, Feedback und der Lesemodus.
extension AppModel {
    /// Sammelt Impressionen und schreibt sie gebündelt, damit Scrollen keine Schreiblast erzeugt.
    func noteImpression(of article: Article) {
        guard let id = article.id else { return }
        pendingImpressions[id] = article.sourceID
        guard impressionFlush == nil else { return }
        impressionFlush = Task {
            try? await Task.sleep(for: .seconds(2))
            let batch = pendingImpressions.map { (articleID: $0.key, sourceID: $0.value) }
            pendingImpressions = [:]
            impressionFlush = nil
            try? await database.logImpressions(batch)
        }
    }

    /// Lesemodus bei Bedarf: Liefert der Feed nur einen Anriss, wird der Volltext von der Artikelseite geholt.
    /// Das Ergebnis landet in der Datenbank; der Reader aktualisiert sich über die Beobachtung.
    func loadFullTextIfNeeded(_ article: Article) async {
        guard let id = article.id, let url = article.url, article.needsFullText else { return }
        let feedText = [article.title, article.excerpt].compactMap { $0 }.joined(separator: " ")
        do {
            let result = try await extractor.extract(from: url, feedText: feedText)
            try? await database.saveFullText(articleID: id, content: result.contentHTML, isAccessibleForFree: result.isAccessibleForFree,
                                             failure: FullTextFailure(result: result))
        } catch {
            try? await database.saveFullText(articleID: id, content: nil, isAccessibleForFree: nil, failure: FullTextFailure(error: error))
        }
    }

    /// Der Lesemodus darf für diese Website die Cookies aus dem Browser der App mitschicken (eigene Zustimmung oder
    /// Anmeldung). Was dort bisher scheiterte, versucht er danach noch einmal.
    func allowReaderCookies(for url: URL) async {
        guard let site = ReaderCookies.site(of: url) else { return }
        await allowReaderCookies(site: site)
    }

    func allowReaderCookies(site: String) async {
        readerCookieSites.insert(site)
        try? await database.resetFailedFullTexts(site: site)
    }

    /// - Returns: ID der Öffnen-Interaktion, um später die Verweildauer nachzutragen.
    func didOpen(_ article: Article) async -> Int64? {
        guard let id = article.id else { return nil }
        noteReading()
        if article.readAt == nil, !isScreenshotDemo {
            try? await provider.markRead([id])
            syncArticles([id], savedChanged: false)
        }
        return try? await database.log(Interaction(articleID: id, sourceID: article.sourceID, type: .open)).id
    }

    func didClose(_ article: Article, openInteractionID: Int64?, dwell: TimeInterval, reachedEnd: Bool) async {
        guard let id = article.id else { return }
        if let openInteractionID {
            try? await database.updateDwell(interactionID: openInteractionID, seconds: dwell)
        }
        if ReadingHeuristics.isReadComplete(dwellSeconds: dwell, wordCount: article.wordCount, reachedEnd: reachedEnd) {
            _ = try? await database.log(Interaction(articleID: id, sourceID: article.sourceID, type: .readComplete, dwellSeconds: dwell))
        }
    }

    func toggleSaved(_ article: Article) async {
        guard let id = article.id else { return }
        try? await database.setSaved(!article.isSaved, articleID: id)
        syncArticles([id], savedChanged: true)
        if !article.isSaved {
            _ = try? await database.log(Interaction(articleID: id, sourceID: article.sourceID, type: .save))
        }
    }

    /// „Mehr davon“ / „Weniger davon“ – wirkt sofort aufs Interessenprofil und das Briefing.
    func giveFeedback(on article: Article, moreLikeThis: Bool) async {
        guard let id = article.id else { return }
        _ = try? await database.log(Interaction(articleID: id, sourceID: article.sourceID, type: moreLikeThis ? .moreLikeThis : .lessLikeThis))
        // Noch nicht eingebettete Artikel zuerst einbetten, damit das Signal nicht wartet.
        try? await pipeline.classify(limit: 50)
        await rebuildBriefing()
    }

    func storyMembers(_ clusterIDs: Set<Int64>) async -> [Int64: [ArticleItem]] {
        (try? await database.clusterMembers(clusterIDs)) ?? [:]
    }

    func clusterSiblings(of article: Article) async -> [ArticleItem] {
        guard let id = article.id else { return [] }
        return (try? await database.clusterSiblings(of: id)) ?? []
    }

    func didShare(_ article: Article) {
        guard let id = article.id else { return }
        Task { try? await database.log(Interaction(articleID: id, sourceID: article.sourceID, type: .share)) }
    }
}
