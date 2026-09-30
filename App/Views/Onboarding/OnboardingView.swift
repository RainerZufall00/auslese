import FeedCore
import Intelligence
import Storage
import SwiftUI

struct OnboardingView: View {
    enum Step: Hashable {
        case interests
        case region(interests: Set<String>)
        case sources(interests: Set<String>, region: String?)
    }

    @State private var path: [Step] = []
    @State private var interests: Set<String> = []
    @State private var region: String?

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeStep { path.append(.interests) }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .interests:
                        InterestsStep(selection: $interests) { path.append(.region(interests: interests)) }
                    case .region(let interests):
                        RegionStep(selection: $region) { path.append(.sources(interests: interests, region: region)) }
                    case .sources(let interests, let region):
                        SourcesStep(interests: interests, regionID: region)
                    }
                }
        }
    }
}

private struct WelcomeStep: View {
    @Environment(AppModel.self) private var model
    let next: () -> Void
    @State private var lookup = AppModel.BackupLookup.searching
    @State private var isRestoring = false
    @State private var restoreError: String?

    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            Image(systemName: "sun.horizon")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.tint)
            VStack(spacing: 12) {
                Text("Dein Briefing statt endloser Liste")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                Text("Eine ruhige, begrenzte Auswahl aus deinen Quellen – jeden Tag neu.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 18) {
                Feature(symbol: "list.bullet.rectangle", title: "Begrenzt statt vollständig", text: "Das Wichtigste und eine Auswahl für dich. Der Rest wartet gebündelt.")
                Feature(symbol: "circle.slash", title: "Kein Ungelesen-Zähler", text: "Artikel altern still ins Archiv, statt sich anzustauen.")
                Feature(symbol: "lock", title: "Alles bleibt auf dem Gerät", text: "Kein Konto, kein Server, kein Tracking.")
            }
            .frame(maxWidth: 440)
            Spacer()
            VStack(spacing: 12) {
                Button(action: next) {
                    Text("Los geht’s").frame(maxWidth: 360)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                backupStatus
                if let restoreError {
                    Text(restoreError).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }
            }
        }
        .padding(24)
        .toolbar(.hidden, for: .navigationBar)
        .task { lookup = await model.lookUpBackup() }
    }

    /// Die App sucht selbst nach einem Backup in der eigenen iCloud – gefunden gibt es einen Knopf dafür.
    @ViewBuilder
    private var backupStatus: some View {
        switch lookup {
        case .searching:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Suche nach einem Backup in iCloud …")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        case .found(let sourceCount, let savedAt):
            Button(action: restore) {
                VStack(spacing: 2) {
                    if isRestoring {
                        ProgressView()
                    } else {
                        Label("Aus iCloud wiederherstellen", systemImage: "icloud.and.arrow.down")
                        Text("\(sourceCount) Quellen · gesichert \(savedAt, format: .relative(presentation: .named))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 360)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(isRestoring)
        case .none, .iCloudUnavailable:
            EmptyView()
        case .failed(let message):
            VStack(spacing: 4) {
                Text("iCloud-Backup konnte nicht gelesen werden.")
                Text(message).foregroundStyle(.tertiary)
                Button("Erneut suchen") {
                    lookup = .searching
                    Task { lookup = await model.lookUpBackup() }
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
    }

    private func restore() {
        isRestoring = true
        restoreError = nil
        Task {
            do {
                try await model.restoreFromBackup()
            } catch {
                restoreError = error.localizedDescription
            }
            isRestoring = false
        }
    }
}

private struct Feature: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct InterestsStep: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: Set<String>
    let next: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Was interessiert dich?")
                    .font(.largeTitle.bold())
                Text("Wähle ein paar Themen. Passende Quellen schlagen wir dir gleich vor.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(model.catalog.interestGroups, id: \.title) { group in
                    Section {
                        ForEach(group.interests) { interest in
                            InterestTile(interest: interest, isSelected: selection.contains(interest.id)) {
                                if selection.contains(interest.id) {
                                    selection.remove(interest.id)
                                } else {
                                    selection.insert(interest.id)
                                }
                            }
                        }
                    } header: {
                        if !group.title.isEmpty {
                            Text(group.title)
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 12)
                        }
                    }
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: next) {
                Text(selection.isEmpty ? "Ohne Auswahl weiter" : "Weiter").frame(maxWidth: 360)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct InterestTile: View {
    let interest: Catalog.Interest
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(spacing: 8) {
                Image(systemName: interest.symbol ?? "square.grid.2x2")
                    .font(.title2)
                    .frame(height: 30)
                Text(interest.title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 88)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(
                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                in: .rect(cornerRadius: 16)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isSelected)
    }
}

/// „Wo wohnst du?“ – optional, für lokale Quellen. Bleibt auf dem Gerät, keine Standortabfrage.
private struct RegionStep: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: String?
    let next: () -> Void
    @State private var query = ""

    var body: some View {
        List {
            Section {
                Text("Dann schlagen wir dir auch lokale Nachrichten vor. Die Auswahl bleibt auf deinem Gerät.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.catalog.topLevelRegions) { region in
                let subregions = model.catalog.subregions(of: region)
                let rows = ([region] + subregions).filter(matches)
                if !rows.isEmpty {
                    Section(region.title) {
                        ForEach(rows) { row in
                            RegionRow(
                                title: row.id == region.id && !subregions.isEmpty ? "Ganz \(region.title)" : row.title,
                                isSelected: selection == row.id
                            ) {
                                selection = selection == row.id ? nil : row.id
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Stadt oder Bundesland")
        .navigationTitle("Wo wohnst du?")
        .safeAreaInset(edge: .bottom) {
            Button(action: next) {
                Text(selection == nil ? "Überspringen" : "Weiter").frame(maxWidth: 360)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding()
        }
    }

    private func matches(_ region: Catalog.Region) -> Bool {
        guard !query.isEmpty else { return true }
        if region.title.localizedStandardContains(query) { return true }
        // Wer nach der Stadt sucht, soll auch das Bundesland sehen – und umgekehrt.
        let parent = region.parent.flatMap { id in model.catalog.regions.first { $0.id == id } }
        return parent?.title.localizedStandardContains(query) ?? false
    }
}

private struct RegionRow: View {
    let title: String
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(.tint).fontWeight(.semibold)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SourcesStep: View {
    static let preselectedPerInterest = 4

    @Environment(AppModel.self) private var model
    let interests: Set<String>
    let regionID: String?
    @State private var selected: Set<URL> = []
    @State private var isFinishing = false
    @State private var usesICloud = true
    @State private var hidesPaywalled = true

    private var region: Catalog.Region? {
        regionID.flatMap { id in model.catalog.regions.first { $0.id == id } }
    }

    private var regionalSources: [Catalog.CatalogSource] {
        regionID.map(model.catalog.sources(forRegion:)) ?? []
    }

    private var suggestions: [(interest: Catalog.Interest, sources: [Catalog.CatalogSource])] {
        var seen = Set(regionalSources.map(\.feedURL))
        return model.catalog.interests
            .filter { interests.contains($0.id) }
            .map { interest in (interest, interest.sources.filter { seen.insert($0.feedURL).inserted }) }
            .filter { !$0.sources.isEmpty }
    }

    private var allSources: [Catalog.CatalogSource] {
        regionalSources + suggestions.flatMap(\.sources)
    }

    var body: some View {
        Form {
            Section {
                Text("Überblicksquellen liefern „Das Wichtigste“, alle anderen deine persönliche Auswahl. Das kannst du später jederzeit ändern.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let region, !regionalSources.isEmpty {
                Section {
                    ForEach(regionalSources) { source in
                        Toggle(isOn: binding(for: source.feedURL)) {
                            CatalogSourceLabel(source: source)
                        }
                    }
                } header: {
                    Label("Aus der Region \(region.title)", systemImage: "mappin.and.ellipse")
                }
            }

            ForEach(suggestions, id: \.interest.id) { group in
                Section {
                    ForEach(group.sources) { source in
                        Toggle(isOn: binding(for: source.feedURL)) {
                            CatalogSourceLabel(source: source)
                        }
                    }
                } header: {
                    HStack {
                        Label(group.interest.title, systemImage: group.interest.symbol ?? "square.grid.2x2")
                        Spacer()
                        let urls = Set(group.sources.map(\.feedURL))
                        if urls.isSubset(of: selected) {
                            Button("Keine") { selected.subtract(urls) }
                        } else {
                            Button("Alle") { selected.formUnion(urls) }
                        }
                    }
                    .font(.subheadline)
                }
            }

            DiscoverySection(header: "Eigene Quelle")
            Section {
                OPMLImportButton()
            }

            Section {
                Toggle("Bezahlartikel ausblenden", isOn: $hidesPaywalled)
            } footer: {
                Text("Artikel, die nur mit Abo lesbar sind, erscheinen dann nicht. Für einzelne Quellen – etwa wenn du dort ein Abo hast – kannst du das später unter Einstellungen → Quellen ändern.")
            }

            Section {
                Toggle("iCloud nutzen", isOn: $usesICloud)
            } footer: {
                Text("Quellen, Interessen und Einstellungen werden gesichert – auf einem neuen Gerät stellst du alles mit einem Tipp wieder her. Gemerkte und gelesene Artikel sind auf deinem iPhone und iPad gleich. Alles Ende-zu-Ende-verschlüsselt in deiner privaten iCloud.")
            }
        }
        .tint(.accentColor)
        .navigationTitle("Deine Quellen")
        .safeAreaInset(edge: .bottom) {
            Button(action: finish) {
                Group {
                    if isFinishing {
                        ProgressView()
                    } else {
                        Text("Briefing starten")
                    }
                }
                .frame(maxWidth: 360)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isFinishing)
            .padding()
        }
        .onAppear {
            if selected.isEmpty {
                // Vorausgewählt: die Region und je Thema die ersten Quellen – der Rest ist ein Tipp entfernt.
                let featured = suggestions.flatMap { $0.sources.prefix(Self.preselectedPerInterest) }
                selected = Set((regionalSources + featured).map(\.feedURL))
            }
        }
    }

    private func binding(for url: URL) -> Binding<Bool> {
        Binding {
            selected.contains(url)
        } set: { isOn in
            if isOn { selected.insert(url) } else { selected.remove(url) }
        }
    }

    private func finish() {
        isFinishing = true
        let sources = allSources.filter { selected.contains($0.feedURL) }
        let iCloud = usesICloud
        if model.configuration.hidePaywalled != hidesPaywalled {
            model.configuration.hidePaywalled = hidesPaywalled
        }
        Task { await model.completeOnboarding(interests: interests, region: regionID, sources: sources, iCloud: iCloud) }
    }
}
