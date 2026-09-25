import Intelligence
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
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
                } header: {
                    Text("Briefing")
                } footer: {
                    Text("Alles, was nicht ins Limit passt, findest du gebündelt unter „Weitere“.")
                }

                Section {
                    Toggle("Bezahlartikel ausblenden", isOn: $model.configuration.hidePaywalled)
                } header: {
                    Text("Inhalte")
                } footer: {
                    Text("Artikel hinter einer Bezahlschranke erscheinen dann nicht im Briefing – außer bei Quellen, für die du ein Abo hinterlegt hast. Werbung und Deals kommen nie ins Briefing.")
                }

                Section("Abonnements") {
                    OPMLImportButton()
                    OPMLExportButton()
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                } footer: {
                    Text("Kein Konto, kein Server, kein Tracking. Alle Daten und Auswertungen bleiben auf diesem Gerät.")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }
}
