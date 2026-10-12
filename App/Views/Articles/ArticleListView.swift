import Intelligence
import Storage
import SwiftUI

/// Chronologische Listen: gemerkte Artikel, alles Aktuelle, das Archiv (mit Volltextsuche) und Themen.
struct ArticleListView: View {
    enum Kind: Hashable {
        case saved
        /// Alles, was gerade aktuell ist – die Kandidaten fürs Briefing.
        case current
        /// Was nicht mehr aktuell ist; die Suche findet alles.
        case archive
        /// Alle Quellen eines Themas, mit Filter nach Quelle.
        case category(String)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.isMagazineLayout) private var isMagazineLayout
    let kind: Kind
    @Binding var selection: Int64?
    @State private var items: [ArticleItem] = []
    @State private var query = ""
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
        .modifier(ReadableWidth(isActive: isMagazineLayout))
        .navigationTitle(title)
        .overlay { emptyState }
        .modifier(SearchableIfArchive(kind: kind, query: $query))
        .observing({ observation }, id: query, delay: query.isEmpty ? .zero : .milliseconds(250)) { items = $0 }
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
        case .saved, .archive: false
        }
    }

    private var observation: DatabaseObservation<[ArticleItem]> {
        switch kind {
        case .saved: model.database.observeSavedArticles()
        case .current: model.database.observeCurrentArticles()
        case .archive: model.database.observeArchive(matching: query.isEmpty ? nil : query)
        case .category(let id): model.database.observeArticles(category: id == AppModel.uncategorized ? nil : id)
        }
    }

    private var title: String {
        switch kind {
        case .saved: String(localized: "Gemerkt")
        case .current: String(localized: "Alle Artikel")
        case .archive: String(localized: "Archiv")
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
            case .category:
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

/// Über die volle iPad-Breite stünden Titel und Quelle weit auseinander – die Liste bleibt auf Lesebreite, scrollt aber überall.
private struct ReadableWidth: ViewModifier {
    let isActive: Bool
    @State private var margin: CGFloat = 0

    func body(content: Content) -> some View {
        if isActive {
            content
                .contentMargins(.horizontal, margin, for: .scrollContent)
                .onGeometryChange(for: CGFloat.self) { max(($0.size.width - 760) / 2, 0) } action: { margin = $0 }
        } else {
            content
        }
    }
}
