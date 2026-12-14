import CloudBackup
import Intelligence
import Storage
import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingBrowserReset = false
    @State private var isShowingWhatsNew = false
    @State private var isTestBuild = false
    @State private var isWorkingOnBackup = false
    @State private var browserDataCleared = false
    @State private var sources: [Source] = []

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        SourceListView()
                    } label: {
                        LabeledContent {
                            Text("\(sources.count)")
                        } label: {
                            Label("Quellen", systemImage: "dot.radiowaves.up.forward")
                        }
                    }
                } footer: {
                    Text("Hinzufügen, bearbeiten, entfolgen – und OPML-Import und -Export.")
                }

                Section {
                    NavigationLink {
                        TripView()
                    } label: {
                        LabeledContent {
                            Text(model.tripLabel)
                        } label: {
                            Label("Urlaubsmodus", systemImage: "airplane")
                        }
                    }
                } footer: {
                    Text("Unterwegs: Nachrichten vom Reiseziel unter „Vor Ort“ im Briefing.")
                }

                Section {
                    Stepper(value: $model.configuration.topStoriesLimit, in: 3...5) {
                        LabeledContent("Das Wichtigste", value: String(localized: "\(model.configuration.topStoriesLimit) Storys"))
                    }
                    Stepper(value: $model.configuration.forYouLimit, in: 5...40, step: 5) {
                        LabeledContent("Für dich", value: String(localized: "\(model.configuration.forYouLimit) Artikel"))
                    }
                    Stepper(value: $model.configuration.perSourceLimit, in: 1...5) {
                        LabeledContent("Pro Quelle höchstens", value: "\(model.configuration.perSourceLimit)")
                    }
                    NavigationLink {
                        MainSourcesView()
                    } label: {
                        LabeledContent("Hauptquellen", value: model.mainSourcesLabel(among: sources))
                    }
                } header: {
                    Text("Briefing")
                } footer: {
                    Text("Alles, was nicht ins Limit passt, findest du gebündelt unter „Weitere“ – und alles Aktuelle unter „Alle Artikel“ in der Themenleiste (vom linken Rand hereinwischen).")
                }

                Section {
                    Picker("Design", selection: $model.design) {
                        ForEach(AppDesign.allCases) { design in
                            Text(design.title).tag(design)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: {
                    Text("Darstellung")
                } footer: {
                    Text("„Lebendig“ bringt Farbe und große Bildkarten. „Ruhig“ ist zurückhaltend und schlicht.")
                }

                Section {
                    Toggle("Bezahlartikel ausblenden", isOn: $model.configuration.hidePaywalled)
                } header: {
                    Text("Inhalte")
                } footer: {
                    Text("Artikel hinter einer Bezahlschranke erscheinen dann weder im Briefing noch unter „Alle Artikel“ und den Themen – außer bei Quellen, für die du sie zeigen willst oder ein Abo hast (Einstellungen → Quellen). Werbung und Deals kommen nie ins Briefing.")
                }

                Section {
                    Toggle("„Kurz gesagt“ im Artikel", isOn: $model.summariesEnabled)
                        .disabled(!model.summarizer.status.isAvailable)
                    Toggle("Tageslage („Kurz gefasst“)", isOn: $model.configuration.showsDailyBriefing)
                        .disabled(!model.summarizer.status.isAvailable || !model.summariesEnabled)
                } header: {
                    Text("Zusammenfassungen")
                } footer: {
                    Text(summaryFooter)
                }

                Section {
                    Toggle("In iCloud sichern", isOn: $model.isBackupEnabled)
                    if model.isBackupEnabled {
                        Button("Jetzt sichern") {
                            isWorkingOnBackup = true
                            Task {
                                await model.backupNow()
                                isWorkingOnBackup = false
                            }
                        }
                        .disabled(isWorkingOnBackup)
                    }
                    NavigationLink("Backups in iCloud") { BackupListView() }
                } header: {
                    Text("iCloud")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let error = model.backupError {
                            Text(error).foregroundStyle(.red)
                        } else if let last = model.lastBackupAt, model.isBackupEnabled {
                            Text("Zuletzt gesichert \(last, format: .relative(presentation: .named)).")
                        }
                        Text("Gesichert werden deine Quellen mit ihren Einstellungen, Interessen, Region und das gelernte Interessenprofil – Ende-zu-Ende-verschlüsselt in deiner privaten iCloud. Weder Apple noch jemand anderes kann es lesen. Artikel werden nicht gesichert.")
                    }
                }

                Section {
                    Toggle("Zwischen Geräten abgleichen", isOn: $model.isSyncEnabled)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if model.isSyncEnabled {
                            if let error = model.syncError {
                                Text(error).foregroundStyle(.red)
                            } else if let last = model.lastSyncAt {
                                Text("Zuletzt abgeglichen \(last, format: .relative(presentation: .named)).")
                            }
                        }
                        Text("Gemerkte und gelesene Artikel sind auf all deinen Geräten mit demselben Apple Account gleich – ebenfalls Ende-zu-Ende-verschlüsselt. Am besten haben beide Geräte dieselben Quellen, etwa über „Aus iCloud wiederherstellen“.")
                    }
                }


                Section {
                    Button("Browserdaten löschen", role: .destructive) { isConfirmingBrowserReset = true }
                        .disabled(browserDataCleared)
                } header: {
                    Text("In-App-Browser")
                } footer: {
                    Text(browserDataCleared
                        ? "Cookies, Logins und Cookie-Einstellungen des In-App-Browsers wurden gelöscht."
                        : "Der In-App-Browser merkt sich Cookies wie Safari – etwa deine Auswahl bei Cookie-Bannern oder Logins für Abos. Der Lesemodus nutzt sie nur für Websites, die du dafür freigegeben hast.")
                }

                if isTestBuild {
                    Section("Entwicklung") {
                        NavigationLink("KI-Test", destination: ModelProbeView())
                        Button("Neuerungen zeigen") { isShowingWhatsNew = true }
                    }
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                } footer: {
                    Text("Kein Konto, kein Server, kein Tracking. Alle Daten und Auswertungen bleiben auf diesem Gerät – außer dem, was du selbst verschlüsselt in deiner iCloud ablegst.")
                }
            }
            .sheet(isPresented: $isShowingWhatsNew) {
                WhatsNewView()
            }
            .confirmationDialog("Browserdaten löschen?", isPresented: $isConfirmingBrowserReset, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    Task {
                        let store = WKWebsiteDataStore.default()
                        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
                        browserDataCleared = true
                    }
                }
            } message: {
                Text("Du wirst auf Websites abgemeldet, und Cookie-Banner erscheinen wieder.")
            }
            .inAppBrowserHost()
            .task { isTestBuild = await TestBuild.isActive() }
            .observing(model.database.observeSources) { sources = $0 }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }

    private var summaryFooter: String {
        switch model.summarizer.status {
        case .available:
            String(localized: "Oben im Artikel erscheinen drei, vier Sätze mit dem Wichtigsten – erzeugt auf diesem iPhone mit Apple Intelligence. Nichts verlässt das Gerät. Die Tageslage fasst so die Storys aus „Das Wichtigste“ zusammen – ein Tipp auf „Kurz gefasst“ zeigt sie. Am Ladekabel entsteht sie schon im Voraus, sonst beim Öffnen.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Dafür muss Apple Intelligence in den Systemeinstellungen eingeschaltet sein.")
        case .modelNotReady:
            String(localized: "Apple Intelligence lädt das Sprachmodell noch – danach geht es los.")
        case .deviceNotEligible, .unavailable:
            String(localized: "Dieses Gerät unterstützt Apple Intelligence nicht.")
        }
    }
}
