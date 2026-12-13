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
    @Binding var page: BriefingPage
    @Binding var selection: Int64?
    @State private var briefing: Briefing?
    @State private var items: [ArticleItem] = []
    @State private var isShowingDaily = false

    var body: some View {
        List(selection: $selection) {
            if model.tripDestinations.count > 1 {
                DestinationPicker(current: destination.id, page: $page)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
            }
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
        .onAppear { model.lastTripDestination = destination.id }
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

/// Oben im Briefing-Tab während der Reise: „Zuhause“ oder „Reise“ (bei einem Ziel dessen Name). Zwischen mehreren
/// Reisezielen wechselt man auf der Reiseseite selbst (`DestinationPicker`).
struct TravelSwitcher: View {
    @Environment(AppModel.self) private var model
    @Binding var page: BriefingPage

    var body: some View {
        let destinations = model.tripDestinations
        Picker("Nachrichten", selection: isAway) {
            Text("Zuhause").tag(false)
            Text(destinations.count == 1 ? destinations[0].name() : String(localized: "Reise")).tag(true)
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var isAway: Binding<Bool> {
        Binding {
            if case .destination = page { true } else { false }
        } set: { isAway in
            guard isAway else { page = .briefing; return }
            let destinations = model.tripDestinations
            let last = destinations.first { $0.id == model.lastTripDestination }
            if let destination = last ?? destinations.first { page = .destination(destination.id) }
        }
    }
}

/// Bei mehreren Reisezielen oben auf der Reiseseite: die Länder in Reihenfolge der Reise.
struct DestinationPicker: View {
    @Environment(AppModel.self) private var model
    let current: String
    @Binding var page: BriefingPage

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.tripDestinations) { destination in
                    let isCurrent = destination.id == current
                    Button {
                        withAnimation { page = .destination(destination.id) }
                    } label: {
                        Text(destination.name())
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .foregroundStyle(isCurrent ? Color.white : Color.primary)
                            .background(Capsule().fill(isCurrent ? Color.accentColor : Color.secondary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
}
