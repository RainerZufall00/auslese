import Intelligence
import Storage
import SwiftUI

/// Chronologische Listen: gemerkte Artikel, alles Aktuelle, das Archiv (mit Volltextsuche), einzelne Quellen und Themen.
struct ArticleListView: View {
    enum Kind: Hashable {
        case saved
        /// Alles, was gerade aktuell ist – die Kandidaten fürs Briefing.
        case current
        /// Was nicht mehr aktuell ist; die Suche findet alles.
        case archive
        case source(Int64)
        /// Alle Quellen eines Themas, mit Filter nach Quelle.
        case category(String)
    }

    @Environment(AppModel.self) private var model
    let kind: Kind
    @Binding var selection: Int64?
    @State private var items: [ArticleItem] = []
    @State private var source: Source?
    @State private var query = ""
    @State private var isEditingSource = false
    @State private var sourceFilter: Int64?

    var body: some View {
        List(selection: $selection) {
            if case .category = kind, topicSources.count > 1 {
                SourceFilterBar(sources: topicSources, selection: $sourceFilter)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            ForEach(visibleItems) { item in
                ArticleRow(article: item.article, source: item.source)
                    .tag(item.id)
                    .contextMenu { ArticleContextMenu(article: item.article) }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .overlay { emptyState }
        .modifier(SearchableIfArchive(kind: kind, query: $query))
        .toolbar {
            if case .source = kind, source != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Quelle bearbeiten", systemImage: "slider.horizontal.3") { isEditingSource = true }
                }
            }
        }
        .sheet(isPresented: $isEditingSource) {
            if let source {
                NavigationStack { SourceSettingsView(source: source) }
                    .inAppBrowserHost()
            }
        }
        .task(id: query) {
            if !query.isEmpty {
                try? await Task.sleep(for: .milliseconds(250)) // Tippen entprellen
            }
            do {
                for try await items in observation {
                    self.items = items
                }
            } catch {}
        }
        .task {
            guard case .source(let id) = kind else { return }
            do {
                for try await source in model.database.observeSource(id: id) {
                    self.source = source
                }
            } catch {}
        }
    }

    /// Die Quellen des Themas, alphabetisch – für die Filterleiste.
    private var topicSources: [Source] {
        var seen: Set<Int64> = []
        return items.map(\.source)
            .filter { $0.id.map { seen.insert($0).inserted } ?? false }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var visibleItems: [ArticleItem] {
        var visible = items
        if hidesPaywalled {
            visible = visible.filter { !$0.article.isPaywalled || $0.source.allowsPaywalled }
        }
        guard let sourceFilter else { return visible }
        return visible.filter { $0.article.sourceID == sourceFilter }
    }

    /// Aktuelles und Themen folgen der Einstellung wie das Briefing; Gemerktes und das Archiv zeigen alles.
    private var hidesPaywalled: Bool {
        switch kind {
        case .current, .category: model.configuration.hidePaywalled
        case .saved, .archive, .source: false
        }
    }

    private var observation: DatabaseObservation<[ArticleItem]> {
        switch kind {
        case .saved: model.database.observeSavedArticles()
        case .current: model.database.observeCurrentArticles()
        case .archive: model.database.observeArchive(matching: query.isEmpty ? nil : query)
        case .source(let id): model.database.observeArticles(sourceID: id)
        case .category(let id): model.database.observeArticles(category: id == AppModel.uncategorized ? nil : id)
        }
    }

    private var title: String {
        switch kind {
        case .saved: String(localized: "Gemerkt")
        case .current: String(localized: "Alle Artikel")
        case .archive: String(localized: "Archiv")
        case .source: source?.title ?? ""
        case .category(let id): model.categoryTitle(id)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if visibleItems.isEmpty {
            switch kind {
            case .saved:
                ContentUnavailableView(
                    "Nichts gemerkt",
                    systemImage: "bookmark",
                    description: Text("Gemerkte Artikel bleiben hier, auch wenn sie aus dem Briefing verschwinden.")
                )
            case .archive where !query.isEmpty:
                ContentUnavailableView.search(text: query)
            case .current:
                ContentUnavailableView(
                    "Gerade nichts Aktuelles",
                    systemImage: "tray",
                    description: Text("Ältere Artikel findest du im Archiv.")
                )
            case .archive:
                ContentUnavailableView(
                    "Archiv ist leer",
                    systemImage: "archivebox",
                    description: Text("Hierher wandern Artikel, wenn sie nicht mehr aktuell sind. Die Suche findet alle Artikel.")
                )
            case .source, .category:
                ContentUnavailableView("Noch keine Artikel", systemImage: "tray")
            }
        }
    }
}

/// „Alle · heise · Golem · t3n“ – grenzt ein Thema auf eine Quelle ein.
private struct SourceFilterBar: View {
    let sources: [Source]
    @Binding var selection: Int64?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Chip(isSelected: selection == nil) { selection = nil } label: { Text("Alle Quellen") }
                ForEach(sources) { source in
                    Chip(isSelected: selection == source.id) {
                        selection = selection == source.id ? nil : source.id
                    } label: {
                        Text(verbatim: source.title)
                    }
                }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
    }
}

private struct SearchableIfArchive: ViewModifier {
    let kind: ArticleListView.Kind
    @Binding var query: String

    func body(content: Content) -> some View {
        if kind == .archive {
            content.searchable(text: $query, prompt: "Titel, Autor, Text")
        } else {
            content
        }
    }
}
