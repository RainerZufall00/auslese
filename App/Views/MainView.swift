import Storage
import SwiftUI

enum SidebarItem: Hashable {
    case briefing
    case saved
    case archive
    case source(Int64)
}

/// Eine Codebasis für iPhone und iPad: Seitenleiste → Liste → Reader.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarSelection: SidebarItem? = .briefing
    @State private var articleSelection: Int64?
    @State private var preferredColumn = NavigationSplitViewColumn.content

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredColumn) {
            SidebarView(selection: $sidebarSelection)
        } content: {
            switch sidebarSelection {
            case .briefing, nil:
                BriefingView(selection: $articleSelection)
            case .saved:
                ArticleListView(kind: .saved, selection: $articleSelection)
            case .archive:
                ArticleListView(kind: .archive, selection: $articleSelection)
            case .source(let id):
                ArticleListView(kind: .source(id), selection: $articleSelection)
                    .id(id)
            }
        } detail: {
            if let articleSelection {
                ReaderView(articleID: articleSelection)
                    .id(articleSelection)
            } else {
                ContentUnavailableView("Kein Artikel ausgewählt", systemImage: "doc.text")
            }
        }
        .onChange(of: sidebarSelection) {
            if model.pendingArticleID == nil { articleSelection = nil }
        }
        .onChange(of: model.pendingArticleID, initial: true) { _, id in
            guard let id else { return }
            sidebarSelection = .briefing
            articleSelection = id
            preferredColumn = .detail
            model.pendingArticleID = nil
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem?
    @State private var sources: [Source] = []
    @State private var isAddingSource = false
    @State private var isShowingSettings = false

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("Briefing", systemImage: "sun.horizon").tag(SidebarItem.briefing)
                Label("Gemerkt", systemImage: "bookmark").tag(SidebarItem.saved)
                Label("Archiv", systemImage: "archivebox").tag(SidebarItem.archive)
            }
            Section("Quellen") {
                ForEach(sources) { source in
                    if let id = source.id {
                        SourceLabel(source: source).tag(SidebarItem.source(id))
                    }
                }
            }
        }
        .navigationTitle(AppInfo.displayName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Quelle hinzufügen", systemImage: "plus") { isAddingSource = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Einstellungen", systemImage: "gearshape") { isShowingSettings = true }
            }
        }
        .sheet(isPresented: $isAddingSource) {
            AddSourceView()
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView()
        }
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    self.sources = sources
                }
            } catch {}
        }
    }
}

private struct SourceLabel: View {
    let source: Source

    var body: some View {
        Label {
            HStack {
                Text(source.title)
                    .lineLimit(1)
                Spacer()
                if let symbol = source.health.symbol, source.health != .stale {
                    Image(systemName: symbol)
                        .foregroundStyle(source.health.tint)
                        .imageScale(.small)
                        .accessibilityLabel(Text(source.health.title))
                }
            }
        } icon: {
            Image(systemName: source.role == .overview ? "globe" : "dot.radiowaves.up.forward")
        }
    }
}
