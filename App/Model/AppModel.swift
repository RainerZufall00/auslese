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
    let pipeline: RefreshPipeline
    let extractor: ArticleExtractor
    let defaults: UserDefaults
    let backupStore: any BackupStore
    let summarizer: any Summarizer

    /// Ein Artikel, den ein Deep Link (z. B. aus dem Widget) öffnen möchte.
    var pendingArticleID: Int64?

    private(set) var isRefreshing = false
    private var needsAnotherRefresh = false
    /// Hält der laufende Abruf neue Artikel zurück? Fragt währenddessen jemand ausdrücklich, gilt das nicht mehr.
    private var holdsNewArticles = false
    /// So viele neue Artikel stehen in einem berechneten, aber noch nicht gezeigten Briefing (Hinweis im Briefing).
    private(set) var waitingNewArticles = 0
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

    /// Impressionen, die noch geschrieben werden (siehe `noteImpression`).
    @ObservationIgnored var pendingImpressions: [Int64: Int64] = [:]
    @ObservationIgnored var impressionFlush: Task<Void, Never>?
    /// Zuletzt für „Kurz gesagt“ zerlegter Artikeltext – der Reader fragt beim Öffnen mehrmals nach.
    @ObservationIgnored var summaryParagraphsCache: (key: String, paragraphs: [String])?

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
    /// - Parameter holdingNewArticles: Beim automatischen Abruf im Vordergrund ein Briefing mit neuen Artikeln
    ///   zurückhalten, bis der Nutzer es übernimmt. Ziehen zum Aktualisieren und eigene Aktionen zeigen es sofort.
    func refresh(inBackground: Bool = false, holdingNewArticles: Bool = false) async {
        guard !isRefreshing else {
            needsAnotherRefresh = true
            if !holdingNewArticles { holdsNewArticles = false }
            return
        }
        isRefreshing = true
        holdsNewArticles = holdingNewArticles
        defer { isRefreshing = false }
        repeat {
            needsAnotherRefresh = false
            do {
                await assignCategories()
                try? await pipeline.updateInterestSeeds(chosenInterests)
                // Niedrige Priorität: Einbetten und Lesemodus (SwiftSoup, JavaScriptCore) sollen der Oberfläche
                // keine Rechenzeit wegnehmen – sonst ruckelt das Scrollen während des Aktualisierens.
                let pipeline = pipeline, configuration = configuration, holding = holdsNewArticles
                waitingNewArticles = try await Task(priority: .utility) {
                    try await pipeline.refresh(configuration: configuration, embeddingLimit: inBackground ? 100 : 400, holdingNewArticles: holding)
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
    /// Kämen dabei oben neue Artikel hinzu, wartet das neue Briefing auf `showWaitingBriefing()`.
    func refreshIfNeeded() async {
        guard hasCompletedOnboarding else { return }
        if let lastRefreshAt, Date.now.timeIntervalSince(lastRefreshAt) < Self.refreshInterval {
            guard !isRefreshing else { return }
            waitingNewArticles = (try? await pipeline.rebuildBriefing(configuration: configuration, holdingNewArticles: true).waitingNewArticles) ?? 0
        } else {
            await refresh(holdingNewArticles: true)
        }
    }

    /// Berechnet das Briefing neu und zeigt es sofort.
    func rebuildBriefing() async {
        _ = try? await pipeline.rebuildBriefing(configuration: configuration)
        waitingNewArticles = 0
    }

    /// „Neue Artikel“ antippen: das zurückgehaltene Briefing zeigen – frisch berechnet, damit nichts Abgelaufenes drin ist.
    func showWaitingBriefing() async {
        await rebuildBriefing()
    }

    func runHygieneIfDue() async {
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

    var chosenInterests: [Catalog.Interest] {
        catalog.interests.filter { selectedInterests.contains($0.id) }
    }
}
