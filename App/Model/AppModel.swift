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
    /// So lange im Hintergrund, und es liest niemand mehr mitten in der Liste (siehe `noteReading`).
    static let readingPause: TimeInterval = 30 * 60
    static let hygieneInterval: TimeInterval = 7 * 86400

    let database: AppDatabase
    /// Die Datenbank ließ sich nicht öffnen, `database` ist nur ein leerer Ersatz im Speicher. Dann wird weder abgerufen
    /// noch gesichert oder abgeglichen – ein leeres Backup würde das gute ersetzen. `RootView` zeigt den Grund.
    let databaseError: String?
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
    /// Die Feeds werden gerade geholt („Wird aktualisiert …“). Einbetten und Vorladen laufen danach still weiter.
    private(set) var isFetching = false
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherRefresh = false
    /// Darf der laufende Abruf ein geändertes Briefing zurückhalten? Eigene Aktionen heben das auf.
    @ObservationIgnored private var holdsChanges = false
    /// Liest der Nutzer gerade im Briefing? Dann baut sich die Liste nicht von selbst um – geänderte Briefings
    /// warten auf einen Tipp. Beginnt mit dem ersten Scrollen oder einem geöffneten Artikel, endet nach einer Pause.
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var backgroundedAt: Date?
    /// Ein berechnetes, aber noch nicht gezeigtes Briefing (Hinweis unten im Briefing).
    private(set) var waitingChange: BriefingChange?
    private(set) var lastRefreshAt: Date?
    var refreshError: String?

    var hasCompletedOnboarding: Bool {
        didSet {
            defaults.set(hasCompletedOnboarding, forKey: Keys.onboarding)
            // Wer gerade erst eingerichtet hat, braucht keine Neuerungen.
            if hasCompletedOnboarding { defaults.set(WhatsNew.version, forKey: Keys.whatsNew) }
        }
    }

    /// Das zuletzt angesehene Reiseziel – „Reise“ oben im Briefing-Tab öffnet es wieder.
    var lastTripDestination: String?
    @ObservationIgnored var placeMatchers: [String: PlaceMatcher] = [:]

    /// „Neu in Version …“ nach einem Update einmal zeigen (`WhatsNewView`).
    var isShowingWhatsNew = false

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

    /// Websites, für die der Lesemodus die Cookies aus dem Browser der App mitschickt – nach eigener Zustimmung
    /// oder Anmeldung des Nutzers dort (siehe `ReaderCookies`). Bleibt auf dem Gerät, wie die Cookies selbst.
    var readerCookieSites: Set<String> {
        didSet {
            defaults.set(readerCookieSites.sorted(), forKey: Keys.readerCookieSites)
            readerCookies.update(readerCookieSites)
        }
    }
    @ObservationIgnored let readerCookies: ReaderCookies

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

    // MARK: Tageslage (siehe AppModel+Daily)

    /// Zusammenfassungen der Tageslage, während sie entstehen (Artikel-ID → bisheriger Text, leer = wartet aufs erste Wort).
    var summaryDrafts: [Int64: String] = [:]
    @ObservationIgnored var dailyTask: Task<Void, Never>?
    @ObservationIgnored var needsAnotherDailyPass = false
    /// Urlaubsmodus: übersetzte Überschriften unter „Vor Ort“, nach Artikel (nur im Speicher, siehe `AppModel+Trip`).
    var translatedTitles: [Int64: String] = [:]
    /// Sprachen, deren Übersetzung scheiterte oder abgelehnt wurde – bis zum nächsten Start nicht noch einmal fragen.
    @ObservationIgnored var failedTranslationLanguages: Set<String> = []
    /// Während der Vorbereitung am Ladekabel darf das Modell auch im Hintergrund arbeiten.
    @ObservationIgnored var allowsBackgroundSummaries = false

    /// Die laufende App – für Kurzbefehle, die ohne View-Umgebung starten (`DailyBriefingIntent`).
    static weak var current: AppModel?

    init(
        database: AppDatabase,
        databaseError: String? = nil,
        catalog: Catalog,
        http: any HTTPClient = URLSessionHTTPClient(),
        backupStore: any BackupStore = CloudKitBackupStore(containerIdentifier: AppModel.iCloudContainer),
        summarizer: any Summarizer = AppModel.defaultSummarizer(),
        defaults: UserDefaults = .standard
    ) {
        self.database = database
        self.databaseError = databaseError
        self.catalog = catalog
        self.defaults = defaults
        self.backupStore = backupStore
        self.summarizer = summarizer
        self.summariesEnabled = defaults.object(forKey: Keys.summaries) as? Bool ?? true
        self.design = defaults.string(forKey: Keys.design).flatMap(AppDesign.init(rawValue:)) ?? .vivid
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
        let cookieSites = Set(defaults.stringArray(forKey: Keys.readerCookieSites) ?? [])
        let readerCookies = ReaderCookies(sites: cookieSites)
        self.readerCookieSites = cookieSites
        self.readerCookies = readerCookies
        self.provider = LocalProvider(database: database, http: http)
        self.discovery = FeedDiscovery(http: http)
        self.extractor = ArticleExtractor(http: http, cookies: readerCookies)
        self.pipeline = RefreshPipeline(
            database: database,
            provider: provider,
            embedder: ContextualEmbedder(),
            prefetchExtractor: ArticleExtractor(http: URLSessionHTTPClient(session: URLSessionHTTPClient.makeSession(respectsLowDataMode: true)),
                                                cookies: readerCookies),
            paywallChecker: extractor,
            places: Dictionary(catalog.destinations.map { ($0.id, $0.places ?? []) }, uniquingKeysWith: { first, _ in first })
        )
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.onboarding)
        self.isShowingWhatsNew = defaults.bool(forKey: Keys.onboarding) && defaults.string(forKey: Keys.whatsNew) != WhatsNew.version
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
        do {
            return AppModel(database: try AppDatabase.onDisk(at: url), catalog: loadCatalog())
        } catch {
            return AppModel(database: try! AppDatabase.inMemory(), databaseError: error.localizedDescription, catalog: loadCatalog())
        }
    }

    /// Der Katalog aus dem App-Bundle, übersetzt über die Tabelle `Catalog` (Themen, Gruppen, Regionen).
    static func loadCatalog() -> Catalog {
        let catalog = Bundle.main.url(forResource: "catalog", withExtension: "json")
            .flatMap { try? Catalog.load(from: $0) } ?? .empty
        let language = Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "de"
        return catalog.localized(language: language) { title in
            Bundle.main.localizedString(forKey: title, value: title, table: "Catalog")
        }
    }

    static let iCloudContainer = "iCloud.app.auslese.Auslese"

    enum Keys {
        static let summaries = "summariesEnabled"
        static let design = "design"
        static let backupEnabled = "isBackupEnabled"
        static let lastBackup = "lastBackupAt"
        static let backupID = "backupID"
        static let syncEnabled = "isSyncEnabled"
        static let onboarding = "hasCompletedOnboarding"
        static let whatsNew = "whatsNewSeenVersion"
        static let interests = "selectedInterests"
        static let region = "selectedRegion"
        static let lastRefresh = "lastRefreshAt"
        static let lastHygiene = "lastHygieneAt"
        static let configuration = "briefingConfiguration"
        static let paywallDefaultApplied = "paywallDefaultApplied"
        static let readerCookieSites = "readerCookieSites"
    }

    /// `auslese://article/<id>` – vom Widget.
    func handle(_ url: URL) {
        guard url.scheme == "auslese", url.host() == "article",
              let id = url.pathComponents.last.flatMap({ Int64($0) })
        else { return }
        pendingArticleID = id
    }

    // MARK: - Aktualisieren

    /// Läuft bereits ein Abruf, wird danach genau ein weiterer angehängt – so gehen neu abonnierte Quellen nicht
    /// verloren. Der Aufrufer wartet in beiden Fällen, bis alles durch ist.
    /// Im Hintergrund werden weniger Artikel eingebettet, damit das Zeitfenster reicht.
    /// - Parameter holdingChanges: Automatischer Abruf – liest der Nutzer gerade, wartet ein geändertes Briefing
    ///   auf einen Tipp. Eigene Aktionen (Quelle hinzufügen, Wiederherstellen …) zeigen es sofort.
    func refresh(inBackground: Bool = false, holdingChanges: Bool = false) async {
        guard databaseError == nil else { return }
        if let running = refreshTask {
            needsAnotherRefresh = true
            if !holdingChanges { holdsChanges = false }
            await running.value
            return
        }
        holdsChanges = holdingChanges
        // Niedrige Priorität: Einbetten und Lesemodus (SwiftSoup, JavaScriptCore) sollen der Oberfläche
        // keine Rechenzeit wegnehmen – sonst ruckelt das Scrollen während des Aktualisierens.
        let task = Task(priority: .utility) { await runRefreshes(inBackground: inBackground) }
        refreshTask = task
        await task.value
    }

    private func runRefreshes(inBackground: Bool) async {
        isRefreshing = true
        defer {
            isRefreshing = false
            isFetching = false
            refreshTask = nil
        }
        repeat {
            needsAnotherRefresh = false
            isFetching = true
            do {
                await moveRenamedFeeds()
                await assignCategories()
                try? await pipeline.updateInterestSeeds(chosenInterests)
                waitingChange = try await pipeline.refresh(
                    configuration: configuration,
                    embeddingLimit: inBackground ? 100 : 400,
                    holdChanges: { @MainActor [weak self] in
                        guard let self else { return false }
                        return holdsChanges && isInReadingSession
                    },
                    feedsDone: { @MainActor [weak self] in self?.isFetching = false }
                )
                lastRefreshAt = .now
                defaults.set(lastRefreshAt, forKey: Keys.lastRefresh)
                refreshError = nil
                // Im Hintergrund fasst `prepareInBackground` selbst zusammen (und sonst darf das Modell dort nicht).
                if !inBackground { prepareDailyBriefing() }
            } catch is CancellationError {
                return
            } catch {
                refreshError = error.localizedDescription
                // Auch ohne Netz räumt das Briefing Abgelaufenes aus.
                await rebuildBriefing(holdingChanges: holdsChanges)
            }
            // Auch währenddessen kann ein weiterer Abruf angefragt werden – dann gilt er noch für diesen Durchlauf.
            if !needsAnotherRefresh {
                await runHygieneIfDue()
                // Das Profil lernt beim Lesen dazu – höchstens einmal am Tag mitsichern.
                if lastBackupAt.map({ Date.now.timeIntervalSince($0) > 86400 }) ?? true { scheduleBackup() }
            }
        } while needsAnotherRefresh
    }

    /// Ziehen zum Aktualisieren. Läuft schon ein Abruf, wird nicht alles noch einmal geholt – sein Ergebnis
    /// erscheint aber sofort, auch ein schon zurückgehaltenes.
    func refreshByUser() async {
        guard !isScreenshotDemo else { return }
        guard let running = refreshTask else { return await refresh() }
        holdsChanges = false
        await running.value
        if waitingChange != nil { await rebuildBriefing() }
    }

    /// Beim Öffnen: Feeds nur bei Bedarf holen, das Briefing aber immer neu berechnen, damit Abgelaufenes
    /// verschwindet. Liest der Nutzer gerade, wartet das neue Briefing auf `showWaitingBriefing()`.
    func refreshIfNeeded() async {
        guard hasCompletedOnboarding, !isScreenshotDemo, databaseError == nil else { return }
        if let lastRefreshAt, Date.now.timeIntervalSince(lastRefreshAt) < Self.refreshInterval {
            guard refreshTask == nil else { return }
            await rebuildBriefing(holdingChanges: true)
        } else {
            // Nach einer Pause gleich ausräumen, was abgelaufen ist – der Abruf selbst dauert ein paar Sekunden.
            if refreshTask == nil, !isInReadingSession { await rebuildBriefing() }
            await refresh(holdingChanges: true)
        }
    }

    /// Berechnet das Briefing neu und zeigt es sofort – mit `holdingChanges` nur, wenn gerade niemand liest.
    /// - Returns: Ob das neue Briefing gezeigt wird.
    @discardableResult
    func rebuildBriefing(holdingChanges: Bool = false) async -> Bool {
        endFinishedTripIfQuiet()
        let holdChanges: RefreshPipeline.HoldPolicy? = holdingChanges
            ? { @MainActor [weak self] in self?.isInReadingSession ?? false }
            : nil
        guard let update = try? await pipeline.rebuildBriefing(configuration: configuration, holdChanges: holdChanges) else { return false }
        waitingChange = update.waiting
        if update.waiting == nil { prepareDailyBriefing() }
        return update.waiting == nil
    }

    /// Hinweis unten im Briefing antippen: das wartende Briefing zeigen – frisch berechnet, damit nichts
    /// Abgelaufenes drin ist.
    func showWaitingBriefing() async -> Bool {
        await rebuildBriefing()
    }

    // MARK: Lesesitzung

    /// Erstes Scrollen im Briefing oder ein geöffneter Artikel: Ab jetzt baut sich die Liste nicht mehr von selbst um.
    func noteReading() {
        isReading = true
    }

    func didEnterBackground() {
        backgroundedAt = .now
        scheduleBackgroundRefresh()
        scheduleBriefingPreparation()
    }

    /// Nach einer längeren Pause liest niemand mehr mitten in der Liste – das nächste Briefing erscheint gleich.
    func didBecomeActive() {
        isReading = isInReadingSession
        backgroundedAt = nil
        // Was die Nacht nicht geschafft hat: gleich mit dem gespeicherten Briefing anfangen, der Abruf läuft parallel.
        prepareDailyBriefing()
    }

    private var isInReadingSession: Bool {
        guard isReading else { return false }
        guard let backgroundedAt else { return true }
        return Date.now.timeIntervalSince(backgroundedAt) < Self.readingPause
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
        guard hasCompletedOnboarding, !isScreenshotDemo else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshIdentifier)
        request.earliestBeginDate = .now.addingTimeInterval(60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Läuft die Zeit ab, bricht iOS die Aufgabe ab – dann auch den Abruf, statt ihn mitten im Speichern einzufrieren.
    func refreshInBackground() async {
        scheduleBackgroundRefresh()
        await withTaskCancellationHandler {
            await refresh(inBackground: true, holdingChanges: true)
        } onCancel: {
            Task { @MainActor in self.refreshTask?.cancel() }
        }
    }

    /// App-Store-Screenshots: feste Demo-Daten, kein Abruf, kein iCloud (siehe `ScreenshotDemo`).
    var isScreenshotDemo: Bool {
        #if DEBUG
        ScreenshotDemo.isActive
        #else
        false
        #endif
    }

    var chosenInterests: [Catalog.Interest] {
        catalog.interests.filter { selectedInterests.contains($0.id) }
    }
}

extension AppModel {
    /// Neuerungen gesehen – erst mit der nächsten Version wieder.
    func dismissWhatsNew() {
        isShowingWhatsNew = false
        defaults.set(WhatsNew.version, forKey: Keys.whatsNew)
    }
}
