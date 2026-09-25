import FeedCore
import Storage
import SwiftUI

enum AppTab: Hashable {
    case briefing
    case saved
    case sources
    case search
}

/// Eine Codebasis für iPhone und iPad: Tabs unten (Liquid Glass), in jedem Tab Liste → Reader.
/// Auf dem iPad stehen Liste und Reader nebeneinander.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = AppTab.briefing
    @State private var briefingSelection: Int64?
    @State private var briefingColumn = NavigationSplitViewColumn.sidebar
    /// Statt des Briefings ein Thema durchstöbern (Auswahl oben links).
    @State private var briefingTopic: String?
    @State private var isShowingSettings = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Briefing", systemImage: "sun.horizon", value: AppTab.briefing) {
                ControlledReadingSplit(selection: $briefingSelection, preferredColumn: $briefingColumn) { selection in
                    Group {
                        if let briefingTopic {
                            ArticleListView(kind: .category(briefingTopic), selection: selection)
                                .id(briefingTopic)
                        } else {
                            BriefingView(selection: selection)
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            TopicMenu(topic: $briefingTopic)
                        }
                        settingsButton
                    }
                }
            }
            Tab("Gemerkt", systemImage: "bookmark", value: AppTab.saved) {
                ReadingSplit { selection in
                    ArticleListView(kind: .saved, selection: selection)
                }
            }
            Tab("Quellen", systemImage: "dot.radiowaves.up.forward", value: AppTab.sources) {
                SourcesTab(settingsButton: settingsButton)
            }
            Tab("Archiv", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                ReadingSplit { selection in
                    ArticleListView(kind: .archive, selection: selection)
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(isPresented: $isShowingSettings) {
            SettingsView()
        }
        .onChange(of: model.pendingArticleID, initial: true) { _, id in
            // Deep Link aus dem Widget: im Briefing-Tab öffnen.
            guard let id else { return }
            tab = .briefing
            briefingTopic = nil
            briefingSelection = id
            briefingColumn = .detail
            model.pendingArticleID = nil
        }
    }

    private var settingsButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Einstellungen", systemImage: "gearshape") { isShowingSettings = true }
        }
    }
}

/// Oben links im Briefing: zwischen Briefing und den Themen deiner Quellen wechseln.
private struct TopicMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var topic: String?
    @State private var categories: [String] = []

    var body: some View {
        Menu {
            Picker("Ansicht", selection: $topic) {
                Label("Briefing", systemImage: "sun.horizon").tag(String?.none)
                Section("Themen") {
                    ForEach(categories, id: \.self) { id in
                        Label(model.categoryTitle(id), systemImage: model.categorySymbol(id)).tag(Optional(id))
                    }
                }
            }
        } label: {
            Label("Themen", systemImage: topic == nil ? "square.grid.2x2" : "square.grid.2x2.fill")
        }
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    categories = model.orderedCategories(of: sources)
                    if let current = topic, !categories.contains(current) { topic = nil }
                }
            } catch {}
        }
    }
}

/// Liste links (bzw. oben im Stapel), Reader rechts – Auswahl von außen gesteuert (für Deep Links).
private struct ControlledReadingSplit<List: View>: View {
    @Binding var selection: Int64?
    @Binding var preferredColumn: NavigationSplitViewColumn
    @ViewBuilder let list: (Binding<Int64?>) -> List

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredColumn) {
            list($selection)
        } detail: {
            ReaderDetail(articleID: selection)
        }
    }
}

/// Dasselbe mit eigener Auswahl.
private struct ReadingSplit<List: View>: View {
    @State private var selection: Int64?
    @State private var column = NavigationSplitViewColumn.sidebar
    @ViewBuilder let list: (Binding<Int64?>) -> List

    var body: some View {
        ControlledReadingSplit(selection: $selection, preferredColumn: $column, list: list)
    }
}

private struct ReaderDetail: View {
    let articleID: Int64?

    var body: some View {
        if let articleID {
            ReaderView(articleID: articleID)
                .id(articleID)
        } else {
            ContentUnavailableView("Kein Artikel ausgewählt", systemImage: "doc.text")
        }
    }
}

// MARK: - Quellen

/// Quellen → Artikel der Quelle → Reader.
private struct SourcesTab<Settings: ToolbarContent>: View {
    @Environment(AppModel.self) private var model
    let settingsButton: Settings

    @State private var sources: [Source] = []
    @State private var sourceSelection: Int64?
    @State private var articleSelection: Int64?
    @State private var isAddingSource = false

    var body: some View {
        NavigationSplitView {
            List(selection: $sourceSelection) {
                ForEach(model.orderedCategories(of: sources), id: \.self) { category in
                    section(Text(model.categoryTitle(category)), sources.filter { $0.category == category })
                }
                section(Text("Ohne Thema"), sources.filter { $0.category == nil })
            }
            .navigationTitle("Quellen")
            .overlay {
                if sources.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Quellen", systemImage: "dot.radiowaves.up.forward")
                    } actions: {
                        Button("Quelle hinzufügen") { isAddingSource = true }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Quelle hinzufügen", systemImage: "plus") { isAddingSource = true }
                }
                settingsButton
            }
        } content: {
            if let sourceSelection {
                ArticleListView(kind: .source(sourceSelection), selection: $articleSelection)
                    .id(sourceSelection)
            } else {
                ContentUnavailableView("Keine Quelle ausgewählt", systemImage: "dot.radiowaves.up.forward")
            }
        } detail: {
            ReaderDetail(articleID: articleSelection)
        }
        .onChange(of: sourceSelection) { articleSelection = nil }
        .sheet(isPresented: $isAddingSource) {
            AddSourceView()
        }
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    self.sources = sources
                }
            } catch {}
        }
    }

    @ViewBuilder
    private func section(_ title: Text, _ matching: [Source]) -> some View {
        if !matching.isEmpty {
            Section {
                ForEach(matching) { source in
                    if let id = source.id {
                        SourceLabel(source: source).tag(id)
                    }
                }
            } header: {
                title
            }
        }
    }
}

private struct SourceLabel: View {
    let source: Source

    var body: some View {
        HStack {
            Text(source.title)
                .lineLimit(1)
            Spacer()
            if source.role == .overview {
                Image(systemName: "newspaper")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                    .accessibilityLabel("Überblicksquelle")
            }
            if source.mode == .highlights {
                Image(systemName: "star")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                    .accessibilityLabel("Nur Highlights")
            }
            if let symbol = source.health.symbol, source.health != .stale {
                Image(systemName: symbol)
                    .foregroundStyle(source.health.tint)
                    .imageScale(.small)
                    .accessibilityLabel(Text(source.health.title))
            }
        }
    }
}
