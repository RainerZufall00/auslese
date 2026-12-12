import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Im Urlaubsmodus eine eigene Seite je Reiseziel im Briefing-Tab: oben, worüber die Quellen dort gerade berichten
/// („Kurz gefasst“ zeigt sie mit Zusammenfassung), darunter alles Aktuelle von dort. Überschriften übersetzt.
struct DestinationPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isMagazineLayout) private var isMagazineLayout
    let destination: Catalog.Destination
    @Binding var selection: Int64?
    @State private var briefing: Briefing?
    @State private var items: [ArticleItem] = []
    @State private var isShowingDaily = false

    var body: some View {
        List(selection: $selection) {
            if !highlights.isEmpty {
                Section {
                    ForEach(highlights) { item in
                        row(item.article, source: item.source, reason: item.reason, clusterSize: item.briefingEntry.clusterSize)
                            .onAppear { model.noteImpression(of: item.article) }
                    }
                } header: {
                    BriefingSectionHeader(
                        title: "Das Wichtigste vor Ort",
                        subtitle: "Worüber die Quellen dort gerade berichten",
                        systemImage: "airplane",
                        action: model.isDailyBriefingActive
                            ? .init(title: "Kurz gefasst", systemImage: "text.quote") { isShowingDaily = true }
                            : nil
                    )
                }
            }
            if !rest.isEmpty {
                Section {
                    ForEach(rest) { item in
                        row(item.article, source: item.source)
                    }
                } header: {
                    BriefingSectionHeader(title: "Alle Artikel", subtitle: "Neueste zuerst", systemImage: "list.bullet")
                }
            }
            if !items.isEmpty {
                TravelNote(articles: articles, destination: destination)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
            }
        }
        .listStyle(.plain)
        .modifier(ReadableWidth(isActive: isMagazineLayout))
        .navigationTitle(destination.name())
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refreshByUser() }
        .overlay {
            if items.isEmpty && highlights.isEmpty {
                ContentUnavailableView(
                    "Noch keine Artikel",
                    systemImage: "airplane",
                    description: Text("Sobald die Quellen vom Reiseziel abgerufen sind, stehen ihre Artikel hier.")
                )
            }
        }
        .observing(model.database.observeBriefing) { briefing = $0 }
        .observing({ [feeds] in model.database.observeCurrentArticles(feeds: feeds) }, id: feeds) { items = $0 }
        .modifier(TravelTranslation(articles: articles))
        .sheet(isPresented: $isShowingDaily) {
            DailyBriefingView(scope: .destination(destination))
        }
    }

    private var feeds: Set<URL> {
        model.trip?.feedsByDestination[destination.id] ?? []
    }

    private var highlights: [BriefingItem] {
        briefing?.travel.filter { model.tripDestination(of: $0)?.id == destination.id } ?? []
    }

    /// Ohne die Storys von oben; Bezahlartikel nach der Einstellung wie im Briefing.
    private var rest: [ArticleItem] {
        let shown = Set(highlights.map(\.id))
        return items.filter { item in
            !shown.contains(item.id)
                && !(model.configuration.hidePaywalled && item.article.isPaywalled && !item.source.allowsPaywalled)
        }
    }

    private var articles: [Article] {
        highlights.map(\.article) + rest.map(\.article)
    }

    private func row(_ article: Article, source: Source, reason: BriefingReason? = nil, clusterSize: Int = 1) -> some View {
        ArticleRow(
            article: article,
            source: source,
            clusterSize: clusterSize,
            reason: reason,
            translatedTitle: article.id.flatMap { model.translatedTitles[$0] }
        )
        .tag(article.id ?? 0)
        .contextMenu {
            ArticleContextMenu(article: article, reason: reason?.text(sourceTitle: source.title))
        }
    }
}

/// Oben im Briefing-Tab während der Reise: zwischen den Nachrichten von zu Hause und denen der Reiseziele wechseln.
/// Bei einem Ziel als Segmente, bei mehreren als Menü – lange Ländernamen passen sonst nicht nebeneinander.
struct TravelSwitcher: View {
    @Environment(AppModel.self) private var model
    @Binding var page: BriefingPage

    var body: some View {
        let destinations = model.tripDestinations
        if destinations.count == 1 {
            picker(destinations, icons: false)
                .pickerStyle(.segmented)
                .fixedSize()
        } else {
            Menu {
                picker(destinations, icons: true)
            } label: {
                HStack(spacing: 4) {
                    Text(title(destinations))
                        .fontWeight(.semibold)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(.primary)
            }
        }
    }

    private func picker(_ destinations: [Catalog.Destination], icons: Bool) -> some View {
        Picker("Nachrichten", selection: $page) {
            option(String(localized: "Zuhause"), systemImage: "house", icons: icons)
                .tag(BriefingPage.briefing)
            ForEach(destinations) { destination in
                option(destination.name(), systemImage: "airplane", icons: icons)
                    .tag(BriefingPage.destination(destination.id))
            }
        }
    }

    @ViewBuilder
    private func option(_ title: String, systemImage: String, icons: Bool) -> some View {
        if icons {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }

    private func title(_ destinations: [Catalog.Destination]) -> String {
        if case .destination(let id) = page, let destination = destinations.first(where: { $0.id == id }) {
            return destination.name()
        }
        return String(localized: "Zuhause")
    }
}

