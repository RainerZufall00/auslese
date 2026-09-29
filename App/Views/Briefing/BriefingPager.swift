import Storage
import SwiftUI

/// Eine Seite im Briefing-Tab: das Briefing selbst, alles Aktuelle oder ein Thema.
enum BriefingPage: Hashable {
    case briefing
    case all
    case topic(String)
}

/// Briefing, „Alle“ und die Themen der eigenen Quellen nebeneinander – oben als Leiste, dazwischen wischen.
struct BriefingPager: View {
    @Environment(AppModel.self) private var model
    @Binding var page: BriefingPage
    @Binding var selection: Int64?
    @State private var topics: [String] = []

    private var pages: [BriefingPage] {
        [.briefing, .all] + topics.map(BriefingPage.topic)
    }

    var body: some View {
        TabView(selection: $page) {
            ForEach(pages, id: \.self) { page in
                content(for: page)
                    .tag(page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .safeAreaBar(edge: .top) {
            PageBar(pages: pages, page: $page)
        }
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    topics = model.browsableTopics(of: sources)
                    if case .topic(let id) = page, !topics.contains(id) { page = .briefing }
                }
            } catch {}
        }
    }

    @ViewBuilder
    private func content(for page: BriefingPage) -> some View {
        switch page {
        case .briefing:
            BriefingView(selection: $selection) {
                withAnimation { self.page = .all }
            }
        case .all:
            ArticleListView(kind: .current, selection: $selection)
                .refreshable { await model.refresh() }
        case .topic(let id):
            ArticleListView(kind: .category(id), selection: $selection)
                .refreshable { await model.refresh() }
        }
    }
}

/// „Briefing · Alle · Technik · Politik …“ – die gewählte Seite bleibt immer sichtbar.
private struct PageBar: View {
    @Environment(AppModel.self) private var model
    let pages: [BriefingPage]
    @Binding var page: BriefingPage

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(pages, id: \.self) { item in
                        Chip(isSelected: item == page) {
                            withAnimation { page = item }
                        } label: {
                            label(for: item)
                        }
                        .id(item)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: page, initial: true) { _, page in
                withAnimation { proxy.scrollTo(page, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private func label(for page: BriefingPage) -> some View {
        switch page {
        case .briefing: Label("Briefing", systemImage: "sun.horizon").labelStyle(.compact)
        case .all: Text("Alle")
        case .topic(let id): Text(verbatim: model.categoryTitle(id))
        }
    }
}

/// Kleine Kapsel zum Auswählen – gefüllt, wenn gewählt.
struct Chip<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        if isSelected {
            Button(action: action) { label().lineLimit(1) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        } else {
            Button(action: action) { label().lineLimit(1) }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
        }
    }
}
