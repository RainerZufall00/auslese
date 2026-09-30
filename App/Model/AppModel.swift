import BackgroundTasks
import CloudBackup
import FeedCore
import Foundation
import Intelligence
import Observation
import Storage

/// Zentraler Zustand der App. Views lesen Daten direkt per Beobachtung aus der Datenbank
/// und lösen Aktionen über dieses Modell aus.
@Observable
final class AppModel {
    static let backgroundRefreshIdentifier = (Bundle.main.bundleIdentifier ?? "Auslese") + ".refresh"
    /// Beim Öffnen wird nur neu geladen, wenn der letzte Abruf länger her ist.
    static let refreshInterval: TimeInterval = 15 * 60
    static let hygieneInterval: TimeInterval = 7 * 86400

    let database: AppDatabase
    let provider: LocalProvider
    let discovery: FeedDiscovery
    let catalog: Catalog
    private let pipeline: RefreshPipeline
    private let extractor: ArticleExtractor
    let defaults: UserDefaults
    let backupStore: any BackupStore
    let summarizer: any Summarizer

    /// Ein Artikel, den ein Deep Link (z. B. aus dem Widget) öffnen möchte.
    var pendingArticleID: Int64?

    private(set) var isRefreshing = false
    private var needsAnotherRefresh = false
    private(set) var lastRefreshAt: Date?
    var refreshError: String?

    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.onboarding) }
    }

    /// Im Onboarding gewählte Interessen – Kaltstart fürs Interessenprofil (Phase 2).
    var selectedInterests: [String]
    /// Im Onboarding gewählte Region für lokale Quellen.
    var selectedRegion: String?

    var configuration: BriefingConfiguration {
        didSet {
            guard configuration != oldValue else { return }
            if let data = try? JSONEncoder().encode(configuration) {
                defaults.set(data, forKey: Keys.configuration)
            }
            Task { await rebuildBriefing() }
            scheduleBackup()
        }
    }

    // MARK: iCloud-Backup (siehe AppModel+Backup)

    /// Opt-in: Quellen und Einstellungen verschlüsselt in der eigenen iCloud sichern.
    var isBackupEnabled: Bool {
        didSet {
            defaults.set(isBackupEnabled, forKey: Keys.backupEnabled)
            if isBackupEnabled { scheduleBackup(immediately: true) }
        }
    }
    var lastBackupAt: Date?
    var backupError: String?
    var backupTask: Task<Void, Never>?

    // MARK: Abgleich zwischen Geräten (siehe AppModel+Sync)

    /// Opt-in: Gemerktes und Gelesenes zwischen den eigenen Geräten abgleichen.
    var isSyncEnabled: Bool {
        didSet {
            guard isSyncEnabled != oldValue else { return }
            defaults.set(isSyncEnabled, forKey: Keys.syncEnabled)
            Task { await applySyncSetting() }
            scheduleBackup()
        }
    }
    var lastSyncAt: Date?
    var syncError: String?
    let readingSync: ReadingSync
    let syncEvents: AsyncStream<ReadingSync.Event>

    /// Ruhige oder lebendige Gestaltung – zum Vergleichen umschaltbar.
    var design: AppDesign {
        didSet { defaults.set(design.rawValue, forKey: Keys.design) }
    }

    /// „Kurz gesagt“ im Reader (Phase 3). Standardmäßig an, wenn Apple Intelligence verfügbar ist.
    var summariesEnabled: Bool {
        didSet { defaults.set(summariesEnabled, forKey: Keys.summaries) }
    }

    private var pendingImpressions: [Int64: Int64] = [:]
    private var impressionFlush: Task<Void, Never>?

    init(
        database: AppDatabase,
        catalog: Catalog,
        http: any HTTPClient = URLSessionHTTPClient(),
        backupStore: any BackupStore = CloudKitBackupStore(containerIdentifier: AppModel.iCloudContainer),
        summarizer: any Summarizer = AppModel.defaultSummarizer(),
        defaults: UserDefaults = .standard
    ) {
        self.database = database
        self.catalog = catalog
        self.defaults = defaults
        self.backupStore = backupStore
        self.summarizer = summarizer
        self.summariesEnabled = defaults.object(forKey: Keys.summaries) as? Bool ?? true
        self.design = defaults.string(forKey: Keys.design).flatMap(AppDesign.init(rawValue:)) ?? .calm
        self.isBackupEnabled = defaults.bool(forKey: Keys.backupEnabled)
        self.lastBackupAt = defaults.object(forKey: Keys.lastBackup) as? Date
        self.isSyncEnabled = defaults.bool(forKey: Keys.syncEnabled)
        let (syncEvents, syncContinuation) = AsyncStream.makeStream(of: ReadingSync.Event.self)
        self.syncEvents = syncEvents
        self.readingSync = ReadingSync(
            containerIdentifier: Self.iCloudContainer,
            database: database,
            stateURL: .applicationSupportDirectory.appending(path: "Sync/engine-state.json"),
            onEvent: { syncContinuation.yield($0) }
        )
        self.provider = LocalProvider(database: database, http: http)
        self.discovery = FeedDiscovery(http: http)
        self.extractor = ArticleExtractor(http: http)
        self.pipeline = RefreshPipeline(
            database: database,
            provider: provider,
            embedder: ContextualEmbedder(),
            prefetchExtractor: ArticleExtractor(http: URLSessionHTTPClient(session: URLSessionHTTPClient.makeSession(respectsLowDataMode: true)))
        )
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.onboarding)
        self.selectedInterests = defaults.stringArray(forKey: Keys.interests) ?? []
        self.selectedRegion = defaults.string(forKey: Keys.region)
        self.lastRefreshAt = defaults.object(forKey: Keys.lastRefresh) as? Date
        var configuration = defaults.data(forKey: Keys.configuration)
            .flatMap { try? JSONDecoder().decode(BriefingConfiguration.self, from: $0) } ?? .default
        // Bezahlartikel sind seit Build 9 standardmäßig ausgeblendet – auch bei bestehenden Installationen, einmalig.
        if !defaults.bool(forKey: Keys.paywallDefaultApplied) {
            configuration.hidePaywalled = true
            defaults.set(true, forKey: Keys.paywallDefaultApplied)
            if let data = try? JSONEncoder().encode(configuration) { defaults.set(data, forKey: Keys.configuration) }
        }
        self.configuration = configuration
    }

    static func live() -> AppModel {
        let url = URL.applicationSupportDirectory.appending(path: "Database/auslese.sqlite")
        let database: AppDatabase
        do {
            database = try AppDatabase.onDisk(at: url)
        } catch {
            assertionFailure("Datenbank konnte nicht geöffnet werden: \(error)")
            database = try! AppDatabase.inMemory()
        }
        let catalog = Bundle.main.url(forResource: "catalog", withExtension: "json")
            .flatMap { try? Catalog.load(from: $0) } ?? .empty
        return AppModel(database: database, catalog: catalog)
    }

    static let iCloudContainer = "iCloud.app.auslese.Auslese"

    enum Keys {
        static let summaries = "summariesEnabled"
        static let design = "design"
        static let backupEnabled = "isBackupEnabled"
        static let lastBackup = "lastBackupAt"
        static let syncEnabled = "isSyncEnabled"
        static let onboarding = "hasCompletedOnboarding"
        static let interests = "selectedInterests"
        static let region = "selectedRegion"
        static let lastRefresh = "lastRefreshAt"
        static let lastHygiene = "lastHygieneAt"
        static let configuration = "briefingConfiguration"
        static let paywallDefaultApplied = "paywallDefaultApplied"
    }

    /// `auslese://article/<id>` – vom Widget.
    func handle(_ url: URL) {
        guard url.scheme == "auslese", url.host() == "article",
              let id = url.pathComponents.last.flatMap({ Int64($0) })
        else { return }
        pendingArticleID = id
    }

    // MARK: - Aktualisieren

    /// Läuft bereits ein Abruf, wird danach genau ein weiterer angehängt – so gehen neu abonnierte Quellen nicht verloren.
    /// Im Hintergrund werden weniger Artikel eingebettet, damit das Zeitfenster reicht.
    func refresh(inBackground: Bool = false) async {
        guard !isRefreshing else {
            needsAnotherRefresh = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            needsAnotherRefresh = false
            do {
                await assignCategories()
                try? await pipeline.updateInterestSeeds(chosenInterests)
                // Niedrige Priorität: Einbetten und Lesemodus (SwiftSoup, JavaScriptCore) sollen der Oberfläche
                // keine Rechenzeit wegnehmen – sonst ruckelt das Scrollen während des Aktualisierens.
                let pipeline = pipeline, configuration = configuration
                try await Task(priority: .utility) {
                    try await pipeline.refresh(configuration: configuration, embeddingLimit: inBackground ? 100 : 400)
                }.value
                lastRefreshAt = .now
                defaults.set(lastRefreshAt, forKey: Keys.lastRefresh)
                refreshError = nil
            } catch is CancellationError {
                return
            } catch {
                refreshError = error.localizedDescription
            }
        } while needsAnotherRefresh
        await runHygieneIfDue()
        // Das Profil lernt beim Lesen dazu – höchstens einmal am Tag mitsichern.
        if lastBackupAt.map({ Date.now.timeIntervalSince($0) > 86400 }) ?? true { scheduleBackup() }
    }

    /// Beim Öffnen: Feeds nur bei Bedarf holen, das Briefing aber immer auffrischen, damit Abgelaufenes still verschwindet.
    func refreshIfNeeded() async {
        guard hasCompletedOnboarding else { return }
        if let lastRefreshAt, Date.now.timeIntervalSince(lastRefreshAt) < Self.refreshInterval {
            await rebuildBriefing()
        } else {
            await refresh()
        }
    }

    func rebuildBriefing() async {
        try? await pipeline.rebuildBriefing(configuration: configuration)
    }

    private func runHygieneIfDue() async {
        let last = defaults.object(forKey: Keys.lastHygiene) as? Date
        guard last.map({ Date.now.timeIntervalSince($0) >= Self.hygieneInterval }) ?? true else { return }
        do {
            try await pipeline.runHygiene()
            defaults.set(Date.now, forKey: Keys.lastHygiene)
        } catch {}
    }

    func scheduleBackgroundRefresh() {
        guard hasCompletedOnboarding else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshIdentifier)
        request.earliestBeginDate = .now.addingTimeInterval(60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func refreshInBackground() async {
        scheduleBackgroundRefresh()
        await refresh(inBackground: true)
    }

    private var chosenInterests: [Catalog.Interest] {
        catalog.interests.filter { selectedInterests.contains($0.id) }
    }

    // MARK: - Quellen

    /// Gibt Quellen ohne Thema das Thema aus dem Katalog (auch bestehenden Abos nach einem Update).
    func assignCategories() async {
        let catalog = catalog
        try? await database.assignMissingCategories { catalog.category(forFeedURL: $0) }
    }

    /// Pseudo-Thema für Quellen ohne Katalog-Thema (z. B. per URL hinzugefügt).
    static let uncategorized = "_ohneThema"

    /// Titel eines Themas für die Oberfläche.
    func categoryTitle(_ id: String) -> String {
        if id == Self.uncategorized { return String(localized: "Weitere Quellen") }
        if id == Catalog.regionalCategory {
            return selectedRegion.flatMap { region in catalog.regions.first { $0.id == region }?.title } ?? String(localized: "Lokales")
        }
        return catalog.interests.first { $0.id == id }?.title ?? id
    }

    /// Die Themen der abonnierten Quellen: Lokales zuerst, dann in Katalogreihenfolge.
    func orderedCategories(of sources: [Source]) -> [String] {
        let used = Set(sources.compactMap(\.category))
        let order = [Catalog.regionalCategory] + catalog.interests.map(\.id)
        return order.filter(used.contains) + used.subtracting(order).sorted()
    }

    /// Die Themen zum Durchblättern im Briefing – wie `orderedCategories`, dazu am Ende die Quellen ohne Thema.
    func browsableTopics(of sources: [Source]) -> [String] {
        orderedCategories(of: sources) + (sources.contains { $0.category == nil } ? [Self.uncategorized] : [])
    }

    func categorySymbol(_ id: String) -> String {
        if id == Self.uncategorized { return "ellipsis.circle" }
        if id == Catalog.regionalCategory { return "mappin.and.ellipse" }
        return catalog.interests.first { $0.id == id }?.symbol ?? "square.grid.2x2"
    }

    /// - Parameter iCloud: Backup und Abgleich zwischen Geräten gleich einschalten.
    func completeOnboarding(interests: Set<String>, region: String?, sources: [Catalog.CatalogSource], iCloud: Bool = false) async {
        for source in sources {
            _ = try? await provider.subscribe(to: source.feedURL, title: source.title, role: source.role)
        }
        selectedInterests = interests.sorted()
        defaults.set(selectedInterests, forKey: Keys.interests)
        selectedRegion = region
        defaults.set(region, forKey: Keys.region)
        hasCompletedOnboarding = true
        if iCloud {
            isSyncEnabled = true
        }
        if iCloud, !isBackupEnabled {
            isBackupEnabled = true // sichert sofort
        } else {
            scheduleBackup()
        }
        await refresh()
    }

    /// - Parameter category: Thema; `nil` übernimmt es aus dem Katalog, falls die Quelle dort steht.
    func subscribe(to feedURL: URL, title: String?, role: SourceRole, category: String? = nil) async throws {
        var source = try await provider.subscribe(to: feedURL, title: title, role: role)
        if let category {
            source.category = category
            try await database.updateSettings(of: source)
        }
        scheduleBackup()
        await refresh()
    }

    func unsubscribe(_ source: Source) async {
        try? await provider.unsubscribe(source)
        scheduleBackup()
        await rebuildBriefing()
    }

    func update(_ source: Source) async {
        guard let id = source.id else { return }
        let previous = try? await database.source(id: id)
        try? await database.updateSettings(of: source)
        if previous?.effectiveVelocity != source.effectiveVelocity {
            try? await pipeline.recomputeExpiry(for: source)
        }
        scheduleBackup()
        await rebuildBriefing()
    }

    /// - Returns: Anzahl neu abonnierter Quellen.
    func importOPML(_ data: Data) async throws -> Int {
        let outlines = try OPML.parse(data)
        let existing = Set(try await database.sources().map(\.feedURL))
        let new = outlines.filter { !existing.contains($0.feedURL) }
        for outline in new {
            _ = try await provider.subscribe(to: outline.feedURL, title: outline.title, role: .interest)
        }
        if !new.isEmpty {
            scheduleBackup()
            await refresh()
        }
        return new.count
    }

    func exportOPML() async throws -> String {
        let outlines = try await database.sources().map {
            OPMLOutline(title: $0.title, feedURL: $0.feedURL, siteURL: $0.siteURL)
        }
        return OPML.export(outlines)
    }

    // MARK: - Hygiene

    func resolve(_ item: HygieneSuggestionItem, accept: Bool) async {
        if accept {
            switch item.hygieneSuggestion.kind {
            case .unfollow, .remove, .reviewOverview:
                await unsubscribe(item.source)
            case .highlightsOnly:
                var source = item.source
                source.mode = .highlights
                await update(source)
            }
        }
        // Beim Entfolgen verschwindet der Vorschlag mit der Quelle; sonst als erledigt markieren.
        try? await database.resolveHygieneSuggestion(id: item.id, as: accept ? .accepted : .dismissed)
    }

    // MARK: - Interaktionen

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

    /// - Returns: ID der Öffnen-Interaktion, um später die Verweildauer nachzutragen.
    /// Lesemodus bei Bedarf: Liefert der Feed nur einen Anriss, wird der Volltext von der Artikelseite geholt.
    /// Das Ergebnis landet in der Datenbank; der Reader aktualisiert sich über die Beobachtung.
    func loadFullTextIfNeeded(_ article: Article) async {
        guard let id = article.id, let url = article.url, article.fullTextFetchedAt == nil,
              article.wordCount < RefreshPipeline.teaserWordCount
        else { return }
        let feedText = [article.title, article.excerpt].compactMap { $0 }.joined(separator: " ")
        let result = try? await extractor.extract(from: url, feedText: feedText)
        try? await database.saveFullText(articleID: id, content: result?.contentHTML, isAccessibleForFree: result?.isAccessibleForFree)
    }

    func didOpen(_ article: Article) async -> Int64? {
        guard let id = article.id else { return nil }
        if article.readAt == nil {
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
