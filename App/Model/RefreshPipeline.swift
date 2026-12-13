import FeedCore
import Foundation
import Intelligence
import Storage
import Synchronization
import WidgetKit

/// Der Ablauf nach dem Öffnen: Feeds holen → Neues speichern → Briefing (schnell) → Neues klassifizieren
/// (Embeddings, Cluster, Profil) → Briefing neu sortieren. Das zuletzt gespeicherte Briefing ist währenddessen
/// sichtbar; die UI aktualisiert sich leise über Beobachtung. Liest der Nutzer gerade, wartet ein geändertes
/// Briefing, bis er es übernimmt – sonst springt die Liste unter dem Finger (siehe `HoldPolicy`).
nonisolated struct RefreshPipeline: Sendable {
    /// Wird vor jedem Speichern eines geänderten Briefings gefragt: `true` = nur berechnen, nicht zeigen.
    typealias HoldPolicy = @Sendable () async -> Bool

    let database: AppDatabase
    let provider: any FeedProvider
    let embedder: any Embedder
    /// Lesemodus für Vorab-Downloads (respektiert den Datensparmodus).
    let prefetchExtractor: ArticleExtractor
    /// Fragt Artikelseiten nach Bezahlschranken. Lädt nur einige KB, deshalb auch im Datensparmodus –
    /// sonst stünden dort lauter Bezahlartikel im Briefing.
    let paywallChecker: ArticleExtractor
    /// Begriffe je Reiseziel (`Catalog.Destination.places`), um Meldungen darüber in den Quellen zu Hause zu finden.
    let places: [String: [String]]

    /// Artikel älter als das hier können durch keine Velocity-Stufe mehr im Briefing landen.
    static let maximumLifetime = Velocity.evergreen.shifted(by: 2).lifetime
    /// Neue Artikel werden gegen dieses Fenster geclustert.
    static let clusterWindow: TimeInterval = 72 * 3600
    /// Artikel ohne Ablauf, aber jünger als das, werden ebenfalls eingebettet.
    static let embeddingWindow: TimeInterval = 48 * 3600
    /// Unter dieser Wortzahl liefert der Feed nur einen Anriss – dann lohnt sich der Lesemodus.
    static let teaserWordCount = 150
    static let maxPrefetchPerRun = 25
    /// Fällt ein Bezahlartikel weg, rückt ein ungeprüfter nach – so oft wird nachgeprüft.
    static let maxPrefetchRounds = 3
    /// So lange zählen frühere Paywall-Funde einer Quelle.
    static let paywallMemory: TimeInterval = 60 * 86400
    static let maxPaywallRechecks = 60
    /// Hängt eine Quelle (bis zu 20 s), erscheint das Übrige trotzdem.
    static let interimBriefingDelay: Duration = .seconds(5)

    /// Einbetten und Clustern laufen nacheinander, auch wenn „Mehr davon“ mitten in einen Abruf fällt –
    /// sonst betten beide dieselben Artikel ein und legen für dieselbe Geschichte zwei Cluster an.
    private let classification = SerialRunner()
    /// Erkannte Sprache je Artikel: Das Briefing wird je Abruf mehrmals neu berechnet, der Text ändert sich nicht.
    private let languages = LanguageCache()

    /// - Parameters:
    ///   - holdChanges: siehe `HoldPolicy`; `nil` zeigt jedes neue Briefing sofort.
    ///   - feedsDone: Die neuen Artikel stehen im Briefing; was folgt, sortiert nur noch leise nach.
    /// - Returns: Die Änderung, die auf einen Tipp wartet; `nil`, wenn das Briefing gezeigt wird.
    @concurrent @discardableResult
    func refresh(
        configuration: BriefingConfiguration,
        embeddingLimit: Int = 400,
        holdChanges: HoldPolicy? = nil,
        feedsDone: (@Sendable () async -> Void)? = nil
    ) async throws -> BriefingChange? {
        let interimBriefing = Task {
            try await Task.sleep(for: Self.interimBriefingDelay)
            try await rebuildBriefing(configuration: configuration, holdChanges: holdChanges)
        }
        do {
            try await provider.refresh { try await store($0) }
        } catch {
            interimBriefing.cancel()
            throw error
        }
        interimBriefing.cancel()
        _ = await interimBriefing.result
        _ = try await rebuildBriefing(configuration: configuration, holdChanges: holdChanges)
        await feedsDone?()
        async let rechecked: Void = recheckPaywalls()
        try await classify(limit: embeddingLimit)
        try await rechecked
        var update = try await rebuildBriefing(configuration: configuration, holdChanges: holdChanges)
        for _ in 0..<Self.maxPrefetchRounds {
            guard try await prefetchFullText(among: update.entries.filter { $0.section != .more }.map(\.articleID)) else { break }
            update = try await rebuildBriefing(configuration: configuration, holdChanges: holdChanges)
        }
        return update.waiting
    }

    // MARK: - Lesemodus

    /// Lädt für die Artikel oben im Briefing (auch einem zurückgehaltenen) den Volltext vorab, wenn der Feed nur
    /// einen Anriss liefert. So öffnen sie sofort, und das Fangnetz für Bezahlschranken, die `isAccessibleForFree`
    /// erst weit hinten in der Seite nennt.
    /// - Returns: Ob sich dabei eine Paywall-Einschätzung geändert hat.
    @concurrent
    func prefetchFullText(among ids: [Int64], now: Date = .now) async throws -> Bool {
        let pending = Array(try await database.articlesNeedingFullText(among: ids, maxWordCount: Self.teaserWordCount).prefix(Self.maxPrefetchPerRun))
        let wasPaywalled = Dictionary(uniqueKeysWithValues: pending.compactMap { article in article.id.map { ($0, article.isPaywalled) } })

        var changed = false
        var results: [FullTextResult] = []
        try await withThrowingTaskGroup(of: FullTextResult?.self) { group in
            var queue = pending[...]
            func startNext() {
                guard let article = queue.popFirst(), let id = article.id, let url = article.url else { return }
                let feedText = [article.title, article.excerpt].compactMap { $0 }.joined(separator: " ")
                group.addTask {
                    do {
                        let result = try await prefetchExtractor.extract(from: url, feedText: feedText)
                        return FullTextResult(articleID: id, content: result.contentHTML, isAccessibleForFree: result.isAccessibleForFree,
                                              failure: FullTextFailure(result: result))
                    } catch is URLError {
                        // Netz weg oder Datensparmodus: Der Artikel bleibt offen fürs nächste Mal.
                        return nil
                    } catch {
                        return FullTextResult(articleID: id, content: nil, isAccessibleForFree: nil, failure: FullTextFailure(error: error))
                    }
                }
            }
            for _ in 0..<4 { startNext() }
            while let finished = try await group.next() {
                if let result = finished {
                    results.append(result)
                    if let free = result.isAccessibleForFree, !free != wasPaywalled[result.articleID] { changed = true }
                }
                startNext()
            }
        }
        // Ein Schreibvorgang statt vieler: Jeder einzelne ließe alle offenen Listen neu laden.
        try await database.saveFullTexts(results, at: now)
        return changed
    }

    // MARK: - Bezahlschranken

    /// Feeds verschweigen Bezahlartikel oft (siehe `ContentFlags`), die Artikelseite nennt sie. Geprüft wird vor dem
    /// Speichern: So taucht nichts Ungeprüftes auf, auch nicht kurz und nicht unter „Weitere“ oder „Alle Artikel“.
    private func checkingPaywalls(of articles: [Article], source: Source, now: Date) async throws -> [Article] {
        guard !source.hasSubscription, let sourceID = source.id else { return articles }
        var new = try await database.unknownArticles(articles)
        let candidates = new.indices
            .filter { !new[$0].isPaywalled && new[$0].url != nil && new[$0].wordCount < Self.teaserWordCount }
            .sorted { new[$0].publishedAt > new[$1].publishedAt }
        guard !candidates.isEmpty else { return new }

        let answers = try await paywallAnswers(for: candidates.map { new[$0] }, sourceID: sourceID, now: now)
        for index in candidates {
            guard let url = new[index].url, let isFree = answers[url] else { continue }
            new[index].paywallCheckedAt = now
            if let isFree { new[index].isPaywalled = !isFree }
        }
        return new
    }

    /// Holt nach, was beim Speichern nicht ging, und fragt auch bereits gespeicherte Artikel: Sonst bliebe eine Quelle
    /// unentdeckt, wenn die Stichprobe neuer Artikel zufällig nur freie traf – und stünde stundenlang unter „Weitere“.
    private func recheckPaywalls(now: Date = .now) async throws {
        let pending = try await database.articlesNeedingPaywallCheck(maxWordCount: Self.teaserWordCount, now: now)
        var budget = Self.maxPaywallRechecks
        var checks: [Int64: Bool?] = [:]
        // Wo am meisten offen ist, fehlt die Auskunft am meisten.
        let bySource = Dictionary(grouping: pending, by: \.sourceID).sorted { $0.value.count > $1.value.count }
        for (sourceID, articles) in bySource where budget > 0 {
            let answers = try await paywallAnswers(for: articles, sourceID: sourceID, now: now, limit: budget)
            budget -= answers.count
            for article in articles {
                if let id = article.id, let url = article.url, let isFree = answers[url] { checks[id] = .some(isFree) }
            }
        }
        try await database.savePaywallChecks(checks, at: now)
    }

    /// Fragt die neuesten Artikel einer Quelle, so viele `PaywallSampling` vorsieht – alle, sobald einer gesperrt ist.
    private func paywallAnswers(for articles: [Article], sourceID: Int64, now: Date, limit: Int = .max) async throws -> [URL: Bool?] {
        let history = try await database.paywallHistory(sourceID: sourceID, since: now.addingTimeInterval(-Self.paywallMemory))
        let count = min(limit, PaywallSampling.checks(checked: history.checked, locked: history.locked, pending: articles.count))
        var answers = await paywallAnswers(for: articles.prefix(count).compactMap(\.url))
        if count < limit, answers.values.contains(false) {
            answers.merge(await paywallAnswers(for: articles.dropFirst(count).prefix(limit - count).compactMap(\.url))) { $1 }
        }
        return answers
    }

    /// - Returns: Die Auskunft je URL (`nil` = die Seite sagt nichts). Scheitert das Netz, fehlt die URL.
    private func paywallAnswers(for urls: [URL]) async -> [URL: Bool?] {
        var answers: [URL: Bool?] = [:]
        await withTaskGroup(of: (URL, Bool?)?.self) { group in
            var queue = urls[...]
            func startNext() {
                guard let url = queue.popFirst() else { return }
                group.addTask {
                    do {
                        return (url, try await paywallChecker.isAccessibleForFree(url))
                    } catch {
                        return nil
                    }
                }
            }
            for _ in 0..<4 { startNext() }
            while let finished = await group.next() {
                if let (url, isFree) = finished { answers[url] = .some(isFree) }
                startNext()
            }
        }
        return answers
    }

    // MARK: - Speichern

    /// Schätzt die Velocity der betroffenen Quellen neu und speichert nur unbekannte Artikel.
    @concurrent
    func store(_ fetched: [FetchedArticle], now: Date = .now) async throws {
        var articles: [Article] = []
        var reestimated: [Source] = []
        var positions: [FeedPositions] = []
        for (sourceID, items) in Dictionary(grouping: fetched, by: \.sourceID) {
            guard let source = try await database.source(id: sourceID) else { continue }

            // Startwert aus der Posting-Frequenz: Feed-Historie plus bereits Gespeichertes.
            let known = try await database.recentPublishDates(sourceID: sourceID)
            let history = Set(known + items.compactMap(\.publishedAt).map { min($0, now) })
            let recent = Array(history.sorted(by: >).prefix(50))
            var velocity = source.velocity
            if let estimate = VelocityEstimator.estimate(publishDates: recent), estimate != source.velocity {
                try await database.updateVelocity(estimate, sourceID: sourceID)
                velocity = estimate
                if source.velocityOverride == nil {
                    var updated = source
                    updated.velocity = estimate
                    reestimated.append(updated)
                }
            }
            let base = source.velocityOverride ?? velocity

            let new = items.map { item in
                let published = min(item.publishedAt ?? now, now)
                return Article(
                    sourceID: sourceID,
                    guid: item.guid,
                    url: item.url,
                    title: item.title,
                    author: item.author,
                    excerpt: item.excerpt,
                    content: item.contentHTML,
                    imageURL: item.imageURL,
                    wordCount: item.wordCount,
                    publishedAt: published,
                    fetchedAt: now,
                    expiresAt: VelocityEstimator.expiresAt(publishedAt: published, base: base, wordCount: item.wordCount, now: now),
                    isSponsored: item.flags.isSponsored,
                    isPaywalled: item.flags.isPaywalled,
                    isNonArticle: item.flags.isNonArticle,
                    isNotLocalNews: item.flags.isNotLocalNews,
                    isSoftNews: item.flags.isSoftNews
                )
            }
            articles += try await checkingPaywalls(of: new, source: source, now: now)
            let ordered = items.sorted { $0.position < $1.position }
            positions.append(FeedPositions(
                sourceID: sourceID,
                entries: ordered.map { (guid: $0.guid, url: $0.url, rank: $0.position) },
                isEditorial: FeedOrder.isEditorial(dates: ordered.compactMap(\.publishedAt))
            ))
        }
        // Neue Artikel und Feed-Positionen in einem Schreibvorgang: Auch neue Artikel bekommen gleich ihre Position.
        try await database.insertNewArticles(articles, positions: positions)
        // Hat sich die Einschätzung geändert, altern auch die bereits gespeicherten Artikel nach der neuen Stufe.
        for source in reestimated {
            try await recomputeExpiry(for: source, now: now)
        }
    }

    // MARK: - Klassifizieren (inkrementell)

    /// Bettet nur Artikel ohne Embedding ein, clustert sie gegen die letzten Tage und lernt aus neuen Interaktionen.
    @concurrent
    func classify(limit: Int = 400) async throws {
        try await classification.run { try await classifyNow(limit: limit, now: .now) }
    }

    @concurrent
    private func classifyNow(limit: Int, now: Date) async throws {
        let pending = try await database.articlesNeedingEmbedding(since: now.addingTimeInterval(-Self.embeddingWindow), now: now, limit: limit)
        var embeddedIDs: Set<Int64> = []
        for batch in pending.chunked(into: 50) {
            try Task.checkCancellation()
            let vectors = await embedder.embed(batch.map(\.text))
            var result: [Int64: [Float]] = [:]
            for (item, vector) in zip(batch, vectors) {
                if let vector { result[item.articleID] = vector }
            }
            try await database.saveEmbeddings(result)
            embeddedIDs.formUnion(result.keys)
        }

        if !embeddedIDs.isEmpty {
            try await cluster(newIDs: embeddedIDs, now: now)
        }
        try await learnProfile(now: now)
    }

    private func cluster(newIDs: Set<Int64>, now: Date) async throws {
        let window = try await database.embeddedArticles(since: now.addingTimeInterval(-Self.clusterWindow))
        let mean = VectorMath.mean(window.map(\.vector))
        let items = window.map { article in
            Clusterer.Item(
                id: article.id,
                publishedAt: article.publishedAt,
                vector: VectorMath.centered(article.vector, mean: mean),
                stems: Keywords.stems(article.title + " " + (article.excerpt?.prefix(200) ?? "")),
                clusterID: article.clusterID
            )
        }
        let new = items.filter { newIDs.contains($0.id) && $0.clusterID == nil }
        let existing = items.filter { !newIDs.contains($0.id) }
        let plan = Clusterer.plan(new: new, existing: existing)
        guard !plan.joins.isEmpty || !plan.newClusters.isEmpty else { return }
        try await database.applyClusters(joins: plan.joins, newClusters: plan.newClusters, now: now)
    }

    /// Schreibt das Interessenprofil mit allen neuen Signalen fort (gleitender Mittelwert).
    @concurrent
    func learnProfile(now: Date = .now) async throws {
        let stored = try await database.interestProfile()
        var vector = stored?.vector
        if vector == nil {
            vector = ProfileLearner.coldStart(seeds: try await database.interestSeeds().map(\.vector))
        }
        var lastID = stored?.lastInteractionID ?? 0
        let (items, _) = try await database.profileInteractions(after: lastID, types: ProfileLearner.learningTypes)
        // Was man im Urlaub über das Reiseziel liest, sagt nichts über die eigenen Interessen.
        let travelSources = Set(try await database.sources().filter { $0.category == Catalog.travelCategory }.compactMap(\.id))
        for item in items {
            if travelSources.contains(item.interaction.sourceID) {
                lastID = item.interaction.id ?? lastID
                continue
            }
            if let weight = ProfileLearner.weight(for: item.interaction.type) {
                vector = ProfileLearner.updated(vector, with: item.vector, weight: weight)
            }
            lastID = item.interaction.id ?? lastID
        }
        guard let vector, stored == nil || !items.isEmpty else { return }
        try await database.saveInterestProfile(InterestProfile(vector: vector, lastInteractionID: lastID, updatedAt: now))
    }

    /// Embeddings der gewählten Interessen – Kaltstart fürs Profil und Grundlage für „Passt zu …“.
    @concurrent
    func updateInterestSeeds(_ interests: [Catalog.Interest]) async throws {
        let existing = Set(try await database.interestSeeds().map(\.id))
        guard existing != Set(interests.map(\.id)) else { return }
        let vectors = await embedder.embed(interests.map(\.seedText))
        let seeds = zip(interests, vectors).compactMap { interest, vector in
            vector.map { InterestSeed(id: interest.id, title: interest.title, vector: $0) }
        }
        try await database.replaceInterestSeeds(seeds)
    }

    // MARK: - Briefing

    struct BriefingUpdate: Sendable {
        var entries: [BriefingEntry]
        /// Die Änderung, deretwegen das Briefing nicht gespeichert wurde; `nil` = gespeichert.
        var waiting: BriefingChange?
    }

    /// - Parameter holdChanges: Sagt sie `true` und änderte sich etwas Sichtbares, wird nur berechnet, nicht gespeichert.
    @concurrent @discardableResult
    func rebuildBriefing(configuration: BriefingConfiguration, holdChanges: HoldPolicy? = nil, now: Date = .now) async throws -> BriefingUpdate {
        let items = try await database.briefingCandidates(now: now)
        let clusterSizes = try await database.clusterSourceCounts(Set(items.compactMap(\.article.clusterID)))
        let raw: [Int64: [Float]] = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            guard let id = item.article.id, let data = item.article.embedding else { return nil }
            return (id, EmbeddingCodec.decode(data))
        })
        let mean = VectorMath.mean(Array(raw.values))
        // Nur wer „Das Wichtigste“ anführen kann, braucht die Sprache (siehe `BriefingCandidate.inAppLanguage`).
        let appLanguage = FoundationModelSummarizer.Language.app.code
        let mainSources = configuration.mainSourceFeeds ?? []
        let trip = configuration.trip
        let detectedLanguages = languages.codes(for: items.compactMap { item in
            let canLead = item.source.role == .overview || mainSources.contains(item.source.feedURL)
                || trip?.destination(of: item.source.feedURL) != nil
            return canLead ? item.article : nil
        })
        // Während der Reise: Meldungen der Quellen zu Hause über ein Reiseziel – außer über das eigene Land.
        let homeRegion = Locale.current.region?.identifier.lowercased()
        let matchers: [(id: String, matcher: PlaceMatcher)] = trip.map { trip in
            guard trip.isActive(at: now) else { return [] }
            return trip.destinations.filter { $0 != homeRegion }.compactMap { id in
                places[id].flatMap(PlaceMatcher.init(terms:)).map { (id, $0) }
            }
        } ?? []
        let candidates = items.compactMap { item -> BriefingCandidate? in
            guard let id = item.article.id, let sourceID = item.source.id else { return nil }
            let isMainSource = mainSources.contains(item.source.feedURL)
            let travelDestination = trip?.destination(of: item.source.feedURL)
            let detected = detectedLanguages[id] ?? nil
            return BriefingCandidate(
                articleID: id,
                sourceID: sourceID,
                role: item.source.role,
                mode: item.source.mode,
                publishedAt: item.article.publishedAt,
                expiresAt: item.article.expiresAt,
                vector: raw[id].map { VectorMath.centered($0, mean: mean) },
                clusterID: item.article.clusterID,
                clusterSourceCount: item.article.clusterID.flatMap { clusterSizes[$0] } ?? 1,
                isPaywalled: item.article.isPaywalled && !item.source.allowsPaywalled,
                publisher: item.source.publisher,
                inAppLanguage: detected.map { $0 == appLanguage } ?? true,
                isMainSource: isMainSource,
                travelDestination: travelDestination,
                editorialRank: item.source.isEditorial ? item.article.feedRank : nil,
                isNotLocalNews: item.article.isNotLocalNews,
                isSoftNews: item.article.isSoftNews,
                aboutDestination: travelDestination == nil
                    ? matchers.first { $0.matcher.matches(title: item.article.title, excerpt: item.article.excerpt) }?.id
                    : nil
            )
        }

        let profile = try await database.interestProfile().map { VectorMath.centered($0.vector, mean: mean) }
        let seeds = try await database.interestSeeds().map { (title: $0.title, vector: VectorMath.centered($0.vector, mean: mean)) }
        let affinity = Dictionary(uniqueKeysWithValues: try await database.sourceStats(now: now).compactMap { stat in
            stat.source.id.map { ($0, SourceAffinity.score(opens: stat.opens, impressions: stat.impressions, velocity: stat.source.effectiveVelocity)) }
        })

        let context = BriefingSelector.Context(
            signals: Ranker.Signals(profile: profile, sourceAffinity: affinity),
            interestSeeds: seeds
        )
        let selection = BriefingSelector.select(candidates, configuration: configuration, context: context, now: now)
        let entries = selection.entries(generatedAt: now)
        if let holdChanges, await holdChanges(),
           let change = BriefingChange(current: try await database.briefingEntries(), next: entries) {
            return BriefingUpdate(entries: entries, waiting: change)
        }
        try await database.replaceBriefing(with: entries)
        try await updateWidget(configuration: configuration)
        return BriefingUpdate(entries: entries, waiting: nil)
    }

    /// Schreibt den Auszug fürs Widget; nur bei geändertem Inhalt wird das Widget neu geladen.
    /// Auch nach neuen Zusammenfassungen der Tageslage (siehe `AppModel+Daily`).
    @concurrent
    func updateWidget(configuration: BriefingConfiguration) async throws {
        let snapshot = WidgetSnapshot(briefing: try await database.briefing(), includesSummaries: configuration.showsDailyBriefing)
        if (try? snapshot.write()) == true {
            await MainActor.run { WidgetCenter.shared.reloadTimelines(ofKind: "BriefingWidget") }
        }
    }

    // MARK: - Pflege

    /// Nach einer geänderten Velocity (geschätzt oder manuell) altern die jüngeren Artikel der Quelle nach der neuen Stufe.
    @concurrent
    func recomputeExpiry(for source: Source, now: Date = .now) async throws {
        guard let sourceID = source.id else { return }
        let recent = try await database.articles(sourceID: sourceID, publishedSince: now.addingTimeInterval(-Self.maximumLifetime))
        var expiry: [Int64: Date] = [:]
        for article in recent {
            guard let id = article.id else { continue }
            expiry[id] = VelocityEstimator.expiresAt(
                publishedAt: article.publishedAt,
                base: source.effectiveVelocity,
                wordCount: article.wordCount,
                now: now
            )
        }
        try await database.updateExpiry(expiry)
    }

    /// Wöchentliche Quellen-Hygiene. Vorschläge, die in den letzten 90 Tagen schon kamen, wiederholen sich nicht.
    /// Danach wird die Datenbank verschlankt (siehe `AppDatabase.trim`).
    @concurrent
    func runHygiene(now: Date = .now) async throws {
        // Reisequellen nicht: Nach der Reise fragt ihre eigene Karte (siehe `AppModel.finishTrip`).
        let stats = try await database.sourceStats(now: now).filter { $0.source.category != Catalog.travelCategory }
        let recent = try await database.hygieneKeys(createdSince: now.addingTimeInterval(-90 * 86400))
        let suggestions = HygieneEvaluator.evaluate(stats, excluding: recent, now: now)
        try await database.insertHygieneSuggestions(suggestions)
        try await database.trim(now: now)
    }
}

/// Merkt sich die erkannte Sprache je Artikel; behält nur die Artikel der letzten Anfrage.
nonisolated private final class LanguageCache: Sendable {
    private let cache = Mutex<[Int64: String?]>([:])

    func codes(for articles: [Article]) -> [Int64: String?] {
        let known = cache.withLock { $0 }
        let recognizer = TextLanguage()
        var result: [Int64: String?] = [:]
        for article in articles {
            guard let id = article.id else { continue }
            result.updateValue(known[id] ?? recognizer.code(of: article.embeddingText), forKey: id)
        }
        cache.withLock { $0 = result }
        return result
    }
}

/// Führt Arbeiten strikt nacheinander aus, in der Reihenfolge der Aufrufe. Bricht der Aufrufer ab, auch seine Arbeit.
private actor SerialRunner {
    private var tail: Task<Void, Never>?

    func run(_ operation: @escaping @Sendable () async throws -> Void) async throws {
        let previous = tail
        let task = Task {
            await previous?.value
            try Task.checkCancellation()
            try await operation()
        }
        tail = Task { _ = await task.result }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

private extension Array {
    nonisolated func chunked(into size: Int) -> [ArraySlice<Element>] {
        stride(from: 0, to: count, by: size).map { self[$0..<Swift.min($0 + size, count)] }
    }
}
