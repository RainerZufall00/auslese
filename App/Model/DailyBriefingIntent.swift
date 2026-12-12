import AppIntents
import FeedCore
import Foundation
import Storage

/// „Tageslage vorlesen“ für Siri und Kurzbefehle – etwa als Automation nach dem Wecker. Liest nur, was schon da ist:
/// Zusammenfassen kann die App per Kurzbefehl nicht, dort drosselt iOS das Modell (Messung 12.12.2026).
nonisolated struct DailyBriefingIntent: AppIntent {
    static var title: LocalizedStringResource { "Tageslage vorlesen" }

    static var description: IntentDescription {
        IntentDescription("Die wichtigsten Storys aus Auslese mit ihren Zusammenfassungen, als Text zum Vorlesen oder für einen Kurzbefehl.")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = await AppModel.current?.dailyBriefingText()
            ?? String(localized: "Gerade gibt es keine Tageslage. Öffne Auslese, um dein Briefing zu aktualisieren.")
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

/// Ohne Einrichtung bei Siri und in Spotlight.
nonisolated struct AusleseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: DailyBriefingIntent(),
            phrases: [
                "\(.applicationName) Tageslage",
                "Tageslage aus \(.applicationName)",
                "Lies die Tageslage aus \(.applicationName) vor",
            ],
            shortTitle: "Tageslage",
            systemImageName: "text.quote"
        )
    }
}

extension AppModel {
    /// Die Tageslage als Vorlesetext: Überschrift und Zusammenfassung jeder Story, ohne Zusammenfassung nur die Überschrift.
    func dailyBriefingText() async -> String {
        guard let briefing = try? await database.briefing(), !briefing.topStories.isEmpty else {
            return String(localized: "Gerade gibt es keine Tageslage. Öffne Auslese, um dein Briefing zu aktualisieren.")
        }
        let time = (briefing.generatedAt ?? .now).formatted(date: .omitted, time: .shortened)
        var parts = [String(localized: "Die Tageslage, Stand \(time).")]
        func read(_ items: [BriefingItem]) {
            for item in items {
                let title = (translatedTitles[item.id] ?? item.article.title).trimmingCharacters(in: .whitespacesAndNewlines)
                parts.append(".!?".contains(title.last ?? ".") ? title : title + ".")
                if let summary = item.article.summary { parts.append(summary) }
            }
        }
        read(briefing.topStories)
        // Im Urlaub: danach „Vor Ort“, aber nur Storys mit Zusammenfassung – fremdsprachige Überschriften liest Siri schlecht.
        let travel = briefing.travel.filter { $0.article.summary != nil }
        for destination in tripDestinations {
            let stories = travel.filter { tripDestination(of: $0)?.id == destination.id }
            guard !stories.isEmpty else { continue }
            parts.append(String(localized: "Vor Ort: \(destination.name())."))
            read(stories)
        }
        return parts.joined(separator: "\n\n")
    }
}
