import BackgroundTasks
import Foundation
import Intelligence
import Storage
import UIKit

/// Tageslage: „Das Wichtigste“ mit je einer Zusammenfassung pro Story – dieselbe wie „Kurz gesagt“ im Reader
/// (`Article.summary`), also nur einmal erzeugt.
///
/// Entstehen können die Zusammenfassungen nur im Vordergrund oder in einem `BGProcessingTask` am Ladekabel. Mit der
/// App im Hintergrund oder per Kurzbefehl drosselt iOS das Modell sofort (Messung 12.12.2026, siehe CLAUDE.md).
/// Im Vordergrund nacheinander: Gleichzeitige Anfragen sind insgesamt nicht schneller, das erste Wort kommt aber später.
extension AppModel {
    static let prepareIdentifier = (Bundle.main.bundleIdentifier ?? "Auslese") + ".prepare"
    /// Im `BGProcessingTask` nach der Tageslage auch die ersten Artikel aus „Für dich“ – gemessen: 20 in rund 3 Minuten.
    static let preparationBudget = 20
    /// Nach so vielen Fehlschlägen in Folge lohnt in diesem Durchgang kein weiterer Versuch.
    static let dailyFailureLimit = 3

    /// Tageslage eingeschaltet und Apple Intelligence bereit – sonst zeigt das Briefing „Das Wichtigste“ wie bisher.
    /// Die App-Store-Screenshots (`ScreenshotDemo`) zeigen vorerst weiter die Bildkarten.
    var isDailyBriefingActive: Bool {
        configuration.showsDailyBriefing && summariesEnabled && summarizer.status.isAvailable && !isScreenshotDemo
    }

    /// Gerade darf das Modell arbeiten: im Vordergrund oder während der Vorbereitung am Ladekabel.
    private var canSummarizeNow: Bool {
        allowsBackgroundSummaries || UIApplication.shared.applicationState != .background
    }

    /// Fasst die Storys der Tageslage nacheinander zusammen, die wichtigste zuerst. Läuft schon ein Durchgang,
    /// schaut er danach noch einmal nach – das Briefing kann sich inzwischen geändert haben.
    func prepareDailyBriefing() {
        guard isDailyBriefingActive, canSummarizeNow else { return }
        guard dailyTask == nil else {
            needsAnotherDailyPass = true
            return
        }
        dailyTask = Task(priority: .utility) {
            repeat {
                needsAnotherDailyPass = false
                await summarizeBriefing(budget: configuration.topStoriesLimit, includesForYou: false)
            } while needsAnotherDailyPass && !Task.isCancelled
            dailyTask = nil
        }
    }

    /// - Parameters:
    ///   - budget: Höchstens so viele Versuche.
    ///   - includesForYou: Nach der Tageslage auch „Für dich“ – dann öffnen sich diese Artikel im Reader ohne Warten.
    /// - Returns: Wie viele Zusammenfassungen neu entstanden sind.
    @discardableResult
    func summarizeBriefing(budget: Int, includesForYou: Bool) async -> Int {
        guard let briefing = try? await database.briefing() else { return 0 }
        // „Vor Ort“ gleich nach der Tageslage: Am Reiseziel sind die Zusammenfassungen das Wichtigste – sie kommen in
        // der Sprache der App, auch wenn die Lokalpresse in Landessprache schreibt.
        let items = briefing.topStories + briefing.travel + (includesForYou ? briefing.forYou : [])
        let shown = Set((briefing.topStories + briefing.travel).map(\.id))
        summaryDrafts = summaryDrafts.filter { shown.contains($0.key) }
        // Früher gescheiterte nicht von selbst wiederholen (wie im Reader).
        let pending = items.filter { $0.article.summary == nil && $0.article.summaryAttemptedAt == nil }.map(\.id)

        var created = 0
        var failures = 0
        for id in pending.prefix(budget) {
            guard !Task.isCancelled, isDailyBriefingActive, canSummarizeNow else { break }
            // Ohne Volltext (Anriss, Volltext noch nicht geladen) sagt `streamSummary` nein – der nächste Durchgang
            // nach dem Vorladen versucht es wieder.
            guard let item = try? await database.article(id: id), let stream = streamSummary(for: item) else { continue }
            if shown.contains(id) { summaryDrafts[id] = "" }
            do {
                for try await partial in stream where shown.contains(id) {
                    summaryDrafts[id] = partial
                }
                guard !Task.isCancelled else { break }
                created += 1
                failures = 0
            } catch let failure as SummaryFailure where !failure.isPermanent {
                // Gedrosselt, ausgelastet oder noch nicht bereit: später wieder, nicht Artikel um Artikel scheitern.
                summaryDrafts[id] = nil
                break
            } catch {
                summaryDrafts[id] = nil
                failures += 1
                if failures >= Self.dailyFailureLimit { break }
            }
        }
        if created > 0 { try? await pipeline.updateWidget(configuration: configuration) }
        return created
    }

    // MARK: - Vorbereitung am Ladekabel

    /// Muss beim Start der App registriert werden, bevor sie fertig geladen ist.
    func registerPreparationTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.prepareIdentifier, using: .main) { [weak self] task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated {
                guard let self else {
                    task.setTaskCompleted(success: false)
                    return
                }
                let work = Task {
                    await self.prepareInBackground()
                    task.setTaskCompleted(success: true)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    /// Plant die nächste Vorbereitung ein (oder sagt sie ab, wenn die Tageslage aus ist). Wann genau sie läuft,
    /// entscheidet iOS – am Ladekabel meist wenige Minuten nach `earliestBeginDate`.
    func scheduleBriefingPreparation(now: Date = .now) {
        guard hasCompletedOnboarding, isDailyBriefingActive else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.prepareIdentifier)
            return
        }
        let request = BGProcessingTaskRequest(identifier: Self.prepareIdentifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = Self.preparationDate(after: now)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Abends und nachts erst gegen Morgen – wer abends ans Ladekabel geht, findet beim Aufwachen eine frische
    /// Tageslage. Tagsüber nach einer Stunde.
    static func preparationDate(after date: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: date)
        guard hour >= 18 || hour < 4 else { return date.addingTimeInterval(3600) }
        let morning = calendar.nextDate(after: date, matching: DateComponents(hour: 4, minute: 30), matchingPolicy: .nextTime)
        return morning ?? date.addingTimeInterval(3600)
    }

    /// Feeds holen, Briefing berechnen, dann die Tageslage und die ersten Artikel aus „Für dich“ zusammenfassen.
    private func prepareInBackground() async {
        scheduleBriefingPreparation()
        allowsBackgroundSummaries = true
        defer { allowsBackgroundSummaries = false }
        await refreshInBackground()
        guard !Task.isCancelled else { return }
        await summarizeBriefing(budget: Self.preparationBudget, includesForYou: true)
    }
}
