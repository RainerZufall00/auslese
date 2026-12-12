import FeedCore
import Storage
import SwiftUI

enum AppTab: Hashable {
    case briefing
    /// Nur mit Tageslage (`AppModel.isDailyBriefingActive`).
    case daily
    case saved
    case search
}

/// Eine Codebasis für iPhone und iPad: Tabs unten (Liquid Glass), in jedem Tab Liste → Reader.
/// Auf dem iPad ist das Briefing ein Magazin über die volle Breite, der Reader öffnet sich im Vollbild;
/// in Gemerkt und Archiv stehen Liste und Reader nebeneinander.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = AppTab.briefing
    @State private var briefingSelection: Int64?
    @State private var briefingColumn = NavigationSplitViewColumn.sidebar
    /// Briefing, „Alle“ oder ein Thema – gewählt in der Themenleiste links.
    @State private var briefingPage = BriefingPage.briefing
    @State private var drawerProgress: CGFloat = 0
    @State private var isShowingSettings = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Briefing", systemImage: "sun.horizon", value: AppTab.briefing) {
                BriefingContainer(selection: $briefingSelection, preferredColumn: $briefingColumn) { selection in
                    BriefingPager(page: $briefingPage, selection: selection, drawerProgress: $drawerProgress)
                        .toolbar { settingsButton }
                }
            }
            if model.isDailyBriefingActive {
                Tab("Tageslage", systemImage: "text.quote", value: AppTab.daily) {
                    DailyBriefingView { isShowingSettings = true }
                }
            }
            Tab("Gemerkt", systemImage: "bookmark", value: AppTab.saved) {
                ReadingSplit { selection in
                    ArticleListView(kind: .saved, selection: selection)
                        .toolbar { settingsButton }
                }
            }
            Tab("Archiv", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                ReadingSplit { selection in
                    ArticleListView(kind: .archive, selection: selection)
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: model.isDailyBriefingActive) {
            if !model.isDailyBriefingActive, tab == .daily { tab = .briefing }
        }
        .overlay {
            if tab == .briefing {
                TopicDrawer(progress: $drawerProgress, page: $briefingPage)
            }
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView()
        }
        #if DEBUG
        .onAppear {
            switch ScreenshotDemo.screen {
            case "topics": drawerProgress = 1
            case "saved": tab = .saved
            default: break
            }
        }
        #endif
        .onChange(of: model.pendingArticleID, initial: true) { _, id in
            // Deep Link aus dem Widget: im Briefing-Tab öffnen.
            guard let id else { return }
            tab = .briefing
            briefingPage = .briefing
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

/// Briefing-Tab: auf dem iPad und dem aufgeklappten iPhone Duo (volle Breite) ein Stapel – Magazin, darüber der
/// Reader im Vollbild. Wird das Fenster schmal (Split View, Stage Manager, Zuklappen), wie auf dem iPhone.
private struct BriefingContainer<List: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Binding var selection: Int64?
    @Binding var preferredColumn: NavigationSplitViewColumn
    @ViewBuilder let list: (Binding<Int64?>) -> List

    var body: some View {
        Group {
            if sizeClass == .regular {
                NavigationStack {
                    list($selection)
                        .environment(\.isMagazineLayout, true)
                        .navigationDestination(item: $selection) { id in
                            ReaderView(articleID: id)
                                .id(id)
                        }
                }
            } else {
                ControlledReadingSplit(selection: $selection, preferredColumn: $preferredColumn, list: list)
            }
        }
        // Der Stapel kennt keine Spalten: Beim Zuklappen bliebe sonst ein offener Artikel unsichtbar.
        .onChange(of: sizeClass) {
            preferredColumn = selection == nil ? .sidebar : .detail
        }
    }
}

/// Liste links (bzw. oben im Stapel), Reader rechts – Auswahl von außen gesteuert (für Deep Links).
private struct ControlledReadingSplit<List: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Binding var selection: Int64?
    @Binding var preferredColumn: NavigationSplitViewColumn
    @ViewBuilder let list: (Binding<Int64?>) -> List

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $preferredColumn) {
            list($selection)
                .environment(\.isSplitExpanded, sizeClass == .regular)
        } detail: {
            ReaderDetail(articleID: selection)
        }
    }
}

extension EnvironmentValues {
    /// Liste und Reader stehen nebeneinander (iPad), die Auswahl bleibt sichtbar.
    /// In der Seitenleiste selbst meldet `horizontalSizeClass` immer `.compact` – deshalb von außen.
    @Entry var isSplitExpanded = false
    /// Briefing-Tab auf dem iPad: Raster über die volle Breite, Listen auf Lesebreite, Reader im Vollbild.
    @Entry var isMagazineLayout = false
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
