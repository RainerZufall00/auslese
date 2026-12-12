import AppIntents

/// KI-Test per Kurzbefehl: Fasst das Modell zusammen, wenn Kurzbefehle die App im Hintergrund startet – etwa über
/// eine Automation „Täglich um 6:30“? Davon hängt ab, ob die Tageslage morgens per Kurzbefehl vorbereitet werden kann.
///
/// App Intents lassen sich nicht nur in Test-Builds einbauen; in App-Store-Builds antwortet die Aktion deshalb nur
/// mit einem Hinweis. Vor einer Veröffentlichung entfernen oder durch die echte Aktion „Briefing vorbereiten“ ersetzen.
nonisolated struct ModelProbeIntent: AppIntent {
    static var title: LocalizedStringResource { "KI-Test ausführen" }

    static var description: IntentDescription {
        IntentDescription("Nur in TestFlight-Builds: fasst 5 Artikel im Hintergrund zusammen und misst, wie lange es dauert.")
    }

    @Dependency private var probe: ModelProbe

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await TestBuild.isActive() else {
            return .result(dialog: "Nur in TestFlight-Builds verfügbar.")
        }
        await probe.run(.shortcut, count: 5)
        let statistics = probe.runs.first.map(ModelProbe.statistics) ?? "Kein Ergebnis"
        return .result(dialog: IntentDialog(stringLiteral: statistics))
    }
}
