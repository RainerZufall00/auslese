import Storage
import SwiftUI

/// Chronologische Listen: gemerkte Artikel, das Archiv (mit Volltextsuche) und einzelne Quellen.
struct ArticleListView: View {
    enum Kind: Hashable {
        case saved
        case archive
        case source(Int64)
    }

    @Environment(AppModel.self) private var model
    let kind: Kind
    @Binding var selection: Int64?
    @State private var items: [ArticleItem] = []
    @State private var source: Source?
    @State private var query = ""
    @State private var isEditingSource = false

    var body: some View {
        List(selection: $selection) {
            ForEach(items) { item in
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

    private var observation: DatabaseObservation<[ArticleItem]> {
        switch kind {
        case .saved: model.database.observeSavedArticles()
        case .archive: model.database.observeArchive(matching: query.isEmpty ? nil : query)
        case .source(let id): model.database.observeArticles(sourceID: id)
        }
    }

    private var title: String {
        switch kind {
        case .saved: String(localized: "Gemerkt")
        case .archive: String(localized: "Archiv")
        case .source: source?.title ?? ""
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if items.isEmpty {
            switch kind {
            case .saved:
                ContentUnavailableView(
                    "Nichts gemerkt",
                    systemImage: "bookmark",
                    description: Text("Gemerkte Artikel bleiben hier, auch wenn sie aus dem Briefing verschwinden.")
                )
            case .archive where !query.isEmpty:
                ContentUnavailableView.search(text: query)
            case .archive, .source:
                ContentUnavailableView("Noch keine Artikel", systemImage: "tray")
            }
        }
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
