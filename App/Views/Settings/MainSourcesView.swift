import Intelligence
import Storage
import SwiftUI

/// Hauptquellen für „Das Wichtigste“ bzw. die Tageslage. Standard: alle Überblicksquellen.
struct MainSourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var sources: [Source] = []

    var body: some View {
        List {
            Section {
                Button {
                    model.configuration.mainSourceFeeds = nil
                } label: {
                    row(isOn: model.configuration.mainSourceFeeds == nil) {
                        Text("Alle Überblicksquellen")
                    }
                }
            } footer: {
                Text("Standard: alle Quellen mit der Rolle „Überblick“.")
            }

            Section {
                ForEach(ordered) { source in
                    Button {
                        toggle(source)
                    } label: {
                        row(isOn: isChosen(source)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                Text(source.role.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Quellen")
            } footer: {
                Text("Oben im Briefing stehen nur Storys dieser Quellen – wie wichtig eine Story ist, zählen aber alle deine Quellen. Für die Tageslage eignen sich Quellen mit frei lesbaren Artikeln, etwa tagesschau oder Deutschlandfunk; bei Bezahlartikeln gibt es nur den Anriss.")
            }
        }
        .navigationTitle("Hauptquellen")
        .observing(model.database.observeSources) { sources = $0 }
    }

    /// Überblicksquellen zuerst, sonst alphabetisch (wie aus der Datenbank).
    private var ordered: [Source] {
        sources.filter { $0.role == .overview } + sources.filter { $0.role != .overview }
    }

    private var overviewFeeds: Set<URL> {
        Set(sources.filter { $0.role == .overview }.map(\.feedURL))
    }

    private func isChosen(_ source: Source) -> Bool {
        model.configuration.mainSourceFeeds?.contains(source.feedURL) ?? (source.role == .overview)
    }

    /// Keine Auswahl oder genau die Überblicksquellen heißt: Standard.
    private func toggle(_ source: Source) {
        var chosen = model.configuration.mainSourceFeeds ?? overviewFeeds
        if chosen.contains(source.feedURL) {
            chosen.remove(source.feedURL)
        } else {
            chosen.insert(source.feedURL)
        }
        model.configuration.mainSourceFeeds = chosen.isEmpty || chosen == overviewFeeds ? nil : chosen
    }

    private func row<Content: View>(isOn: Bool, @ViewBuilder label: () -> Content) -> some View {
        HStack {
            label()
                .foregroundStyle(Color.primary)
            Spacer()
            if isOn {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
            }
        }
        .contentShape(.rect)
    }
}

extension AppModel {
    /// Kurz für die Einstellungen: „Überblicksquellen“, eine Quelle mit Namen oder „3 Quellen“.
    func mainSourcesLabel(among sources: [Source]) -> String {
        guard let feeds = configuration.mainSourceFeeds else { return String(localized: "Überblicksquellen") }
        let chosen = sources.filter { feeds.contains($0.feedURL) }
        if chosen.count == 1 { return chosen[0].title }
        return String(localized: "\(chosen.count) Quellen")
    }
}
