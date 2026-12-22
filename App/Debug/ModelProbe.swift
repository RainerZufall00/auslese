import BackgroundTasks
import FeedCore
import Foundation
import Intelligence
import Observation
import Storage
import UIKit

/// Phase 3, Schritt 0: Misst, wie schnell und zuverlässig das On-Device-Modell Artikel zusammenfasst –
/// im Vordergrund, mit der App im Hintergrund und in einem `BGProcessingTask`. Die Kurzbefehl-Aktion für die Messung
/// vom 12.12.2026 ist wieder entfernt (dort drosselt iOS sofort); `Mode.shortcut` bleibt für gespeicherte Läufe.
/// Für die geplante Tageslage zählt vor allem: Wie viele Zusammenfassungen schafft die App am Stück, ohne im
/// Vordergrund zu sein – und helfen mehrere gleichzeitige Anfragen im Vordergrund?
/// Sichtbar nur in Debug- und TestFlight-Builds (siehe `TestBuild`).
@Observable
@MainActor
final class ModelProbe {
    enum Mode: String, Codable {
        case foreground
        case background
        case processingTask
        /// Gestartet von Kurzbefehle, etwa über eine Automation „Täglich um 6:30“.
        case shortcut
        /// Im Vordergrund, mehrere Anfragen gleichzeitig.
        case parallel

        var title: String {
            switch self {
            case .foreground: "Vordergrund"
            case .background: "App im Hintergrund"
            case .processingTask: "BGProcessingTask"
            case .shortcut: "Kurzbefehl"
            case .parallel: "Vordergrund parallel"
            }
        }
    }

    struct Result: Codable, Identifiable, Hashable {
        var id = UUID()
        var title: String
        var source: String
        var inputWords: Int
        var inputCharacters: Int
        var inputTokens: Int?
        /// Bis der erste Text da ist – das, was man beim Öffnen eines Artikels spürt.
        var timeToFirstText: Double?
        var totalTime: Double
        var summary: String?
        var failure: String?
        var wasInBackground: Bool
    }

    struct Run: Codable, Identifiable, Hashable {
        var id = UUID()
        var mode: Mode
        var startedAt: Date
        var finishedAt: Date?
        var results: [Result] = []
        var note: String?
        /// Anfragen gleichzeitig (nur bei `parallel` mehr als eine).
        var concurrency: Int?
        var onExternalPower: Bool?
        /// Gerät gesperrt: Geschützte Daten sind dann nicht lesbar – läuft das Modell trotzdem?
        var deviceLocked: Bool?

        /// Vom Start bis zum letzten Ergebnis – bei parallelen Läufen der eigentliche Vergleichswert.
        var wallTime: Double? {
            finishedAt.map { $0.timeIntervalSince(startedAt) }
        }

        /// Umstände des Laufs für Kopfzeile und Bericht.
        var circumstances: String? {
            var parts: [String] = []
            if let concurrency, concurrency > 1 { parts.append("\(concurrency) gleichzeitig") }
            if let onExternalPower { parts.append(onExternalPower ? "am Ladekabel" : "Akku") }
            if let deviceLocked { parts.append(deviceLocked ? "gesperrt" : "entsperrt") }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// Was „Kurz gesagt“ im Reader gemacht hat – zum Nachvollziehen auf dem Gerät.
    struct ReaderEntry: Codable, Identifiable, Hashable {
        var id = UUID()
        var date: Date
        var source: String
        var title: String
        var outcome: String
    }

    static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "app.auslese.Auslese") + ".modelprobe"
    private static let storageKey = "debug.modelProbe.runs"
    private static let scheduledKey = "debug.modelProbe.scheduledAt"
    private static let scheduledPowerKey = "debug.modelProbe.scheduledRequiresPower"
    private static let readerLogKey = "debug.modelProbe.readerLog"

    private(set) var readerLog: [ReaderEntry] = []

    @ObservationIgnored private lazy var testBuildCheck = Task { await TestBuild.isActive() }

    /// Nur in Testversionen – im App Store sieht das Protokoll niemand, dann soll es auch nicht auf dem Gerät liegen.
    func logReader(source: String, title: String, outcome: String) {
        Task {
            guard await testBuildCheck.value else { return defaults.removeObject(forKey: Self.readerLogKey) }
            appendToReaderLog(source: source, title: title, outcome: outcome)
        }
    }

    private func appendToReaderLog(source: String, title: String, outcome: String) {
        let entry = ReaderEntry(date: .now, source: source, title: title, outcome: outcome)
        // Derselbe Artikel gerade eben: Eintrag ersetzen (z. B. „Zu wenig Text“ → „Erstellt in 4,2 s“).
        if let first = readerLog.first, first.source == source, first.title == title, Date.now.timeIntervalSince(first.date) < 120 {
            readerLog[0] = entry
        } else {
            readerLog.insert(entry, at: 0)
        }
        readerLog = Array(readerLog.prefix(30))
        if let data = try? JSONEncoder().encode(readerLog) { defaults.set(data, forKey: Self.readerLogKey) }
    }

    let summarizer = FoundationModelSummarizer()
    private let database: AppDatabase
    private let defaults: UserDefaults

    private(set) var runs: [Run] = []
    private(set) var isRunning = false
    private(set) var progress = (done: 0, total: 0)
    private(set) var liveText = ""
    private(set) var processingTaskScheduledAt: Date? {
        didSet { defaults.set(processingTaskScheduledAt, forKey: Self.scheduledKey) }
    }
    private(set) var processingTaskRequiresPower: Bool {
        didSet { defaults.set(processingTaskRequiresPower, forKey: Self.scheduledPowerKey) }
    }

    init(database: AppDatabase, defaults: UserDefaults = .standard) {
        self.database = database
        self.defaults = defaults
        self.processingTaskScheduledAt = defaults.object(forKey: Self.scheduledKey) as? Date
        self.processingTaskRequiresPower = defaults.bool(forKey: Self.scheduledPowerKey)
        if let data = defaults.data(forKey: Self.readerLogKey),
           let log = try? JSONDecoder().decode([ReaderEntry].self, from: data) {
            self.readerLog = log
        }
        if let data = defaults.data(forKey: Self.storageKey),
           let runs = try? JSONDecoder().decode([Run].self, from: data) {
            self.runs = runs
        }
    }

    // MARK: - Läufe

    /// Nach so vielen Fehlschlägen in Folge ist die Grenze gefunden (meist Drosselung) – weitere Versuche
    /// verbrauchen nur die knappe Hintergrundzeit.
    static let consecutiveFailureLimit = 3

    /// - Parameter concurrency: Anfragen gleichzeitig; 1 fasst nacheinander zusammen.
    func run(_ mode: Mode, count: Int, concurrency: Int = 1) async {
        guard !isRunning else { return }
        isRunning = true
        defer {
            isRunning = false
            liveText = ""
        }

        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        var run = Run(mode: mode, startedAt: .now)
        run.concurrency = concurrency
        run.onExternalPower = device.batteryState == .charging || device.batteryState == .full
        run.deviceLocked = !UIApplication.shared.isProtectedDataAvailable
        store(run)

        let candidates = (try? await database.recentArticles(minWordCount: SummaryInput.minimumWords, limit: count * 4)) ?? []
        let inputs = candidates.lazy.compactMap { item -> (ArticleItem, SummaryInput)? in
            let paragraphs = HTMLText.paragraphs(from: item.article.readableContent ?? item.article.excerpt ?? "")
            return SummaryInput.make(title: item.article.title, paragraphs: paragraphs).map { (item, $0) }
        }.prefix(count)
        let work = Array(inputs)
        progress = (0, work.count)
        if work.isEmpty { run.note = "Keine Artikel mit genug Text gefunden." }

        var consecutiveFailures = 0
        await withTaskGroup(of: Result.self) { group in
            var pending = work[...]
            func startNext() -> Bool {
                guard let (item, input) = pending.popFirst() else { return false }
                group.addTask { await self.measure(item, input) }
                return true
            }
            for _ in 0..<max(concurrency, 1) {
                if !startNext() { break }
            }
            while let result = await group.next() {
                run.results.append(result)
                progress.done = run.results.count
                consecutiveFailures = result.failure == nil ? 0 : consecutiveFailures + 1
                store(run)
                if Task.isCancelled {
                    run.note = "Vom System beendet nach \(run.results.count) Artikeln."
                    group.cancelAll()
                    break
                }
                if consecutiveFailures >= Self.consecutiveFailureLimit {
                    run.note = "Nach \(consecutiveFailures) Fehlschlägen in Folge abgebrochen."
                    group.cancelAll()
                    break
                }
                _ = startNext()
            }
        }
        run.finishedAt = .now
        store(run)
    }

    private func measure(_ item: ArticleItem, _ input: SummaryInput) async -> Result {
        let tokens = await summarizer.tokenCount(input)
        let wasInBackground = UIApplication.shared.applicationState == .background
        let clock = ContinuousClock()
        let start = clock.now
        var firstText: Duration?
        var text: String?
        var failure: String?
        liveText = ""
        do {
            for try await partial in summarizer.stream(input) {
                if firstText == nil { firstText = clock.now - start }
                text = partial
                liveText = partial
            }
        } catch let error as SummaryFailure {
            failure = error.label
        } catch is CancellationError {
            failure = "Abgebrochen"
        } catch {
            failure = error.localizedDescription
        }
        return Result(
            title: item.article.title,
            source: item.source.title,
            inputWords: input.wordCount,
            inputCharacters: input.characterCount,
            inputTokens: tokens,
            timeToFirstText: firstText?.seconds,
            totalTime: (clock.now - start).seconds,
            summary: text,
            failure: failure,
            wasInBackground: wasInBackground
        )
    }

    /// Startet nach einer kurzen Pause, damit man die App vorher verlassen kann. iOS gibt der App dann
    /// noch etwa 30 Sekunden – genau die Situation, in der das Modell gedrosselt werden könnte.
    func runWithAppInBackground(after delay: Duration = .seconds(8)) {
        let app = UIApplication.shared
        let token = BackgroundToken()
        let work = Task {
            try? await Task.sleep(for: delay)
            await run(.background, count: 5)
            token.end()
        }
        token.identifier = app.beginBackgroundTask(withName: "KI-Test") {
            work.cancel()
            MainActor.assumeIsolated { token.end() }
        }
    }

    // MARK: - BGProcessingTask

    /// Muss beim Start der App registriert werden, bevor sie fertig geladen ist.
    func registerProcessingTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: .main) { [weak self] task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                guard let self else {
                    task.setTaskCompleted(success: false)
                    return
                }
                let work = Task {
                    self.processingTaskScheduledAt = nil
                    // Mehr Artikel, als die Tageslage bräuchte – damit sichtbar wird, wo iOS die Grenze zieht.
                    await self.run(.processingTask, count: 20)
                    task.setTaskCompleted(success: true)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    /// Frühestens in einer Minute; wann genau, entscheidet iOS (meist, wenn das Gerät ruht und lädt).
    /// - Parameter requiresExternalPower: So wäre die nächtliche Vorbereitung der Tageslage eingeplant – iOS gibt
    ///   Aufgaben am Ladekabel mehr Zeit, vielleicht auch dem Modell mehr Spielraum.
    func scheduleProcessingTask(requiresExternalPower: Bool = false) throws {
        let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
        request.requiresExternalPower = requiresExternalPower
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = .now.addingTimeInterval(60)
        try BGTaskScheduler.shared.submit(request)
        processingTaskScheduledAt = .now
        processingTaskRequiresPower = requiresExternalPower
    }

    // MARK: - Ergebnisse

    func clear() {
        runs = []
        readerLog = []
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.readerLogKey)
    }

    private func store(_ run: Run) {
        if let index = runs.firstIndex(where: { $0.id == run.id }) {
            runs[index] = run
        } else {
            runs.insert(run, at: 0)
        }
        runs = Array(runs.prefix(10))
        if let data = try? JSONEncoder().encode(runs) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    var statusText: String {
        switch summarizer.status {
        case .available: "Verfügbar"
        case .deviceNotEligible: "Gerät unterstützt Apple Intelligence nicht"
        case .appleIntelligenceNotEnabled: "Apple Intelligence ist ausgeschaltet"
        case .modelNotReady: "Modell wird noch geladen"
        case .unavailable: "Nicht verfügbar"
        }
    }

    /// Klartext-Bericht zum Teilen.
    var report: String {
        var lines = [
            "KI-Test – \(Self.deviceIdentifier), iOS \(UIDevice.current.systemVersion)",
            "Modell: \(statusText), Kontext \(summarizer.contextSize) Tokens",
            "",
        ]
        for run in runs {
            lines.append("## \(run.mode.title) – \(run.startedAt.formatted(date: .abbreviated, time: .shortened))")
            lines.append(Self.statistics(for: run))
            if let circumstances = run.circumstances { lines.append(circumstances) }
            if let note = run.note { lines.append(note) }
            for result in run.results {
                let tokens = result.inputTokens.map { "\($0) Tokens" } ?? "\(result.inputCharacters) Zeichen"
                let first = result.timeToFirstText.map { String(format: "%.1f s", $0) } ?? "–"
                lines.append("- \(result.source): \(result.title)")
                lines.append("  \(tokens) · erstes Wort \(first) · fertig \(String(format: "%.1f s", result.totalTime))\(result.wasInBackground ? " · Hintergrund" : "")")
                lines.append("  " + (result.failure.map { "FEHLER: \($0)" } ?? result.summary ?? ""))
            }
            lines.append("")
        }
        if !readerLog.isEmpty {
            lines.append("## Kurz gesagt im Reader")
            for entry in readerLog {
                lines.append("- \(entry.date.formatted(date: .omitted, time: .shortened)) \(entry.source): \(entry.title) → \(entry.outcome)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func statistics(for run: Run) -> String {
        let ok = run.results.filter { $0.failure == nil }
        let failures = run.results.count - ok.count
        let wall = run.wallTime.map { String(format: " · gesamt %.0f s", $0) } ?? ""
        guard !ok.isEmpty else { return "\(run.results.count) Artikel, \(failures) Fehler\(wall)" }
        let first = median(ok.compactMap(\.timeToFirstText))
        let total = median(ok.map(\.totalTime))
        return String(format: "%d Artikel · Median erstes Wort %.1f s · Median fertig %.1f s · %d Fehler",
                      run.results.count, first, total, failures) + wall
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count.isMultiple(of: 2)
            ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
            : sorted[sorted.count / 2]
    }

    private static var deviceIdentifier: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

/// Hält die Kennung der Hintergrundzeit, damit sie genau einmal beendet wird.
@MainActor
private final class BackgroundToken {
    var identifier: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

private extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
