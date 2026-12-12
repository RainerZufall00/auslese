import Intelligence
import SwiftUI

/// Testseite für Phase 3, Schritt 0 – erreichbar über Einstellungen → Entwicklung.
struct ModelProbeView: View {
    @Environment(ModelProbe.self) private var probe
    @State private var message: String?

    var body: some View {
        List {
            Section("Modell") {
                LabeledContent("Status", value: probe.statusText)
                LabeledContent("Kontextfenster", value: "\(probe.summarizer.contextSize) Tokens")
                LabeledContent("Deutsch", value: probe.summarizer.supportsGerman ? "unterstützt" : "nicht unterstützt")
            }

            Section {
                Button("10 Artikel zusammenfassen", systemImage: "text.badge.star") {
                    Task { await probe.run(.foreground, count: 10) }
                }
                Button("Mit App im Hintergrund (5 Artikel)", systemImage: "moon") {
                    probe.runWithAppInBackground()
                    message = "Startet in 8 Sekunden – jetzt die App verlassen und nach etwa einer Minute zurückkommen."
                }
                Button("5 Artikel parallel (3 gleichzeitig)", systemImage: "square.stack.3d.up") {
                    Task { await probe.run(.parallel, count: 5, concurrency: 3) }
                }
                Button("BGProcessingTask einplanen", systemImage: "clock.arrow.circlepath") {
                    schedule(requiresExternalPower: false)
                }
                Button("BGProcessingTask am Ladekabel einplanen", systemImage: "powerplug") {
                    schedule(requiresExternalPower: true)
                }
            } header: {
                Text("Test")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let message { Text(message).foregroundStyle(.primary) }
                    if let scheduled = probe.processingTaskScheduledAt {
                        let date = scheduled.formatted(date: .abbreviated, time: .shortened)
                        Group {
                            if probe.processingTaskRequiresPower {
                                Text("BGProcessingTask (nur am Ladekabel) eingeplant am \(date). Das Ergebnis erscheint unten, sobald iOS ihn gestartet hat.")
                            } else {
                                Text("BGProcessingTask eingeplant am \(date). Das Ergebnis erscheint unten, sobald iOS ihn gestartet hat.")
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    Text("Parallel: Vergleicht die Gesamtzeit mit „10 Artikel zusammenfassen“ – lohnt es, mehrere Zusammenfassungen gleichzeitig anzufragen?")
                    Text("BGProcessingTask: Nach dem Einplanen die App schließen und das iPhone über Nacht gesperrt ans Ladekabel legen. Wann und ob der Task läuft, entscheidet iOS. Er versucht 20 Artikel und hört nach 3 Fehlschlägen in Folge auf.")
                    Text("Kurzbefehl: In der App Kurzbefehle unter Automation → Tageszeit eine Automation mit der Aktion „KI-Test ausführen“ anlegen und „Sofort ausführen“ wählen. Am besten zu einer Zeit, zu der das iPhone gesperrt ist. Das Ergebnis erscheint unten.")
                    #if DEBUG
                    Text("Sofort auslösen (aus Xcode gestartet): App in den Hintergrund, in Xcode pausieren und in der Konsole eingeben:")
                    Text(verbatim: "e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@\"\(ModelProbe.taskIdentifier)\"]")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    #endif
                }
            }
            .disabled(probe.isRunning || !probe.summarizer.status.isAvailable)

            if probe.isRunning {
                Section("Läuft – \(probe.progress.done) von \(probe.progress.total)") {
                    ProgressView(value: Double(probe.progress.done), total: Double(max(probe.progress.total, 1)))
                    if !probe.liveText.isEmpty {
                        Text(probe.liveText).font(.callout)
                    }
                }
            }

            if !probe.readerLog.isEmpty {
                Section("„Kurz gesagt“ im Reader") {
                    ForEach(probe.readerLog) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(entry.source) · \(entry.title)")
                                .font(.footnote.weight(.semibold))
                                .lineLimit(2)
                            Text("\(entry.date.formatted(date: .omitted, time: .shortened)) · \(entry.outcome)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            ForEach(probe.runs) { run in
                Section {
                    Text(ModelProbe.statistics(for: run)).font(.subheadline.weight(.semibold))
                    if let circumstances = run.circumstances {
                        Text(circumstances).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let note = run.note {
                        Text(note).font(.footnote).foregroundStyle(.orange)
                    }
                    ForEach(run.results) { result in
                        ResultRow(result: result)
                    }
                } header: {
                    Text("\(run.mode.title) · \(run.startedAt.formatted(date: .abbreviated, time: .shortened))")
                }
            }
        }
        .navigationTitle("KI-Test")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: probe.report)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Ergebnisse löschen", systemImage: "trash", role: .destructive) { probe.clear() }
            }
        }
    }
}

extension ModelProbeView {
    private func schedule(requiresExternalPower: Bool) {
        do {
            try probe.scheduleProcessingTask(requiresExternalPower: requiresExternalPower)
            message = nil
        } catch {
            message = "Einplanen fehlgeschlagen: \(error.localizedDescription)"
        }
    }
}

private struct ResultRow: View {
    let result: ModelProbe.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(result.source) · \(result.title)")
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
            Text(metrics)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if let failure = result.failure {
                Text(failure).font(.callout).foregroundStyle(.red)
            } else if let summary = result.summary {
                Text(summary).font(.callout)
            }
        }
        .padding(.vertical, 2)
    }

    private var metrics: String {
        let size = result.inputTokens.map { "\($0) Tokens" } ?? "\(result.inputCharacters) Zeichen"
        let first = result.timeToFirstText.map { String(format: "%.1f s", $0) } ?? "–"
        let background = result.wasInBackground ? " · Hintergrund" : ""
        return "\(size) · erstes Wort \(first) · fertig \(String(format: "%.1f s", result.totalTime))\(background)"
    }
}
