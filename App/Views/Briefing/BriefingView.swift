import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Das tägliche, begrenzte Briefing. Kein Ungelesen-Zähler – was nicht ins Limit passt, landet gebündelt in „Weitere“.
struct BriefingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDesign) private var design
    @Environment(\.isMagazineLayout) private var isMagazineLayout
    @Binding var selection: Int64?
    /// Zur Seite „Alle“ wechseln.
    var showAll: () -> Void = {}
    @State private var briefing: Briefing?
    @State private var suggestions: [HygieneSuggestionItem] = []
    @State private var expandedSources: Set<Int64> = []
    /// Alle Artikel der Geschichten im Briefing, für „Auch bei …“.
    @State private var storyMembers: [Int64: [ArticleItem]] = [:]
    /// Nach dem Tipp auf den Hinweis: Spinner, bis das neue Briefing da ist, dann nach oben scrollen.
    @State private var isShowingWaiting = false

    /// Unsichtbarer Anker ganz oben – `List` kennt kein `ScrollPosition`.
    private static let top = "top"

    var body: some View {
        ScrollViewReader { proxy in
            content
                .onChange(of: briefing?.generatedAt) {
                    guard isShowingWaiting else { return }
                    isShowingWaiting = false
                    withAnimation { proxy.scrollTo(Self.top, anchor: .top) }
                }
                // Wer scrollt, liest – ab jetzt baut sich die Liste nicht mehr von selbst um.
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { model.noteReading() }
                }
                #if DEBUG
                .task(id: briefing?.forYou.first?.id) {
                    guard ["forYou", "readerForYou"].contains(ScreenshotDemo.screen), isMagazineLayout,
                          let id = briefing?.forYou.first?.id else { return }
                    try? await Task.sleep(for: .seconds(1))
                    proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.1))
                }
                #endif
        }
        .overlay(alignment: .bottom) {
            if let change = model.waitingChange {
                waitingNotice(change)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.waitingChange != nil)
    }

    /// Ein geändertes Briefing wartet, statt die Liste beim Lesen umzubauen – erst ein Tipp zeigt es.
    private func waitingNotice(_ change: BriefingChange) -> some View {
        Button {
            isShowingWaiting = true
            Task {
                // Hat es nicht geklappt, ändert sich das Briefing nicht – dann auch nicht später unvermittelt hochspringen.
                if await !model.showWaitingBriefing() { isShowingWaiting = false }
            }
        } label: {
            HStack(spacing: 8) {
                if isShowingWaiting {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "arrow.up")
                }
                if change.newArticles > 0 {
                    Text("\(change.newArticles) neue Artikel")
                } else {
                    Text("Briefing aktualisiert")
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.glassProminent)
        .disabled(isShowingWaiting)
    }

    /// iPad: Raster über die volle Breite, sonst die Liste. Beobachtung und Aktualisieren teilen sich beide.
    private var content: some View {
        Group {
            if isMagazineLayout {
                BriefingMagazine(
                    briefing: briefing,
                    suggestions: suggestions,
                    related: related(to:),
                    open: { selection = $0 },
                    showAll: showAll,
                    topID: Self.top
                )
            } else {
                list
            }
        }
        .navigationTitle("Briefing")
        .modifier(BriefingTitleStyle(design: design, subtitle: subtitle))
        .refreshable { await model.refreshByUser() }
        .overlay { emptyState }
        .observing(model.database.observeBriefing) { briefing = $0 }
        .task(id: storyKey) {
            let ids = Set(((briefing?.topStories ?? []) + (briefing?.forYou ?? [])).compactMap(\.article.clusterID))
            storyMembers = await model.storyMembers(ids)
        }
        .observing(model.database.observePendingHygieneSuggestions) { suggestions = $0 }
    }

    private var list: some View {
        List(selection: $selection) {
            Section {
                Color.clear
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .id(Self.top)
            }
            .listSectionSpacing(0)

            if let briefing {
                if design == .vivid, !briefing.isEmpty {
                    GreetingCard(generatedAt: briefing.generatedAt, isRefreshing: model.isFetching)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                if !briefing.topStories.isEmpty, !hidesTopStories {
                    Section {
                        if model.isDailyBriefingActive {
                            rows(briefing.topStories, style: .prominent, showsReason: true, card: design == .vivid ? .vivid : .topStory, summarized: true)
                                .listRowSeparator(.hidden)
                                .listRowInsets(design == .vivid
                                    ? EdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28)
                                    : EdgeInsets(top: 16, leading: 30, bottom: 16, trailing: 30))
                            DailyBriefingNote()
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 4, leading: 28, bottom: 12, trailing: 28))
                                .selectionDisabled()
                        } else if design == .vivid {
                            TopStoryCarousel(
                                items: briefing.topStories,
                                related: related(to:),
                                open: { selection = $0 },
                                appeared: { model.noteImpression(of: $0.article) }
                            )
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 16, trailing: 0))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        } else {
                            rows(briefing.topStories, style: .prominent, showsReason: true, card: .topStory)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 16, leading: 30, bottom: 16, trailing: 30))
                        }
                    } header: {
                        BriefingSectionHeader.topStories(daily: model.isDailyBriefingActive)
                    }
                }

                if !briefing.travel.isEmpty {
                    Section {
                        if design == .vivid {
                            rows(briefing.travel, style: .regular, showsReason: true, card: .vivid, summarized: model.isDailyBriefingActive)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28))
                        } else {
                            rows(briefing.travel, style: .regular, showsReason: true, summarized: model.isDailyBriefingActive)
                        }
                        TravelNote(items: briefing.travel)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 28, bottom: 12, trailing: 28))
                            .selectionDisabled()
                    } header: {
                        BriefingSectionHeader.travel(destination: model.tripDestination?.name())
                    }
                    .modifier(TravelTranslation(items: briefing.travel))
                }

                if !suggestions.isEmpty || model.hasFinishedTrip {
                    Section {
                        if model.hasFinishedTrip {
                            TripEndedRow()
                        }
                        ForEach(suggestions) { item in
                            HygieneSuggestionRow(item: item)
                        }
                    } header: {
                        BriefingSectionHeader(title: "Aufräumen", systemImage: "checklist")
                    }
                }

                if !briefing.forYou.isEmpty {
                    Section {
                        if design == .vivid {
                            rows(briefing.forYou, style: .regular, showsReason: true, card: .vivid)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 14, leading: 28, bottom: 14, trailing: 28))
                        } else {
                            rows(briefing.forYou, style: .regular, showsReason: true)
                        }
                    } header: {
                        BriefingSectionHeader(
                            title: "Für dich",
                            subtitle: "Ausgewählt nach dem, was dich interessiert",
                            systemImage: "sparkles"
                        )
                    }
                }

                if !briefing.more.isEmpty {
                    Section {
                        ForEach(Self.groupedBySource(briefing.more), id: \.source.id) { group in
                            DisclosureGroup(isExpanded: expansion(for: group.source)) {
                                rows(group.items, style: .compact)
                            } label: {
                                LabeledContent(group.source.title) {
                                    Text("\(group.items.count) weitere")
                                }
                            }
                        }
                    } header: {
                        BriefingSectionHeader(title: "Weitere", subtitle: "Der Rest, nach Quelle gebündelt", systemImage: "tray")
                    }
                }

                if !briefing.isEmpty {
                    Button(action: showAll) {
                        Label("Alle aktuellen Artikel auf einen Blick", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 20, leading: 16, bottom: 24, trailing: 16))
                }
            }
        }
        .listStyle(.plain)
        #if DEBUG
        .focusEffectDisabled(ScreenshotDemo.isActive)
        #endif
        .environment(\.defaultMinListRowHeight, 0)
    }

    /// - Parameter summarized: Tageslage – mit Zusammenfassung statt Anriss.
    private func rows(
        _ items: [BriefingItem],
        style: ArticleRow.Style,
        showsReason: Bool = false,
        card: BriefingCard? = nil,
        summarized: Bool = false
    ) -> some View {
        ForEach(items) { item in
            ArticleRow(
                article: item.article,
                source: item.source,
                style: style,
                clusterSize: item.briefingEntry.clusterSize,
                reason: showsReason ? item.reason : nil,
                related: showsReason ? related(to: item) : [],
                openRelated: { selection = $0 },
                summary: summarized ? DailySummary.of(item, drafts: model.summaryDrafts) : nil,
                translatedTitle: model.translatedTitles[item.id]
            )
                .tag(item.id)
                .modifier(BriefingCardRow(card: card, isSelected: selection == item.id))
                .onAppear { model.noteImpression(of: item.article) }
                .contextMenu {
                    ArticleContextMenu(article: item.article, reason: item.reason?.text(sourceTitle: item.source.title))
                }
        }
    }

    /// Ändert sich, wenn das Briefing neu berechnet wurde – dann auch die Geschichten neu laden.
    private var storyKey: [Int64] {
        guard let briefing else { return [] }
        return (briefing.topStories + briefing.forYou).compactMap(\.article.clusterID)
            + [Int64(briefing.generatedAt?.timeIntervalSince1970 ?? 0)]
    }

    /// Dieselbe Geschichte bei anderen Quellen – pro Quelle nur der neueste Artikel.
    private func related(to item: BriefingItem) -> [ArticleItem] {
        guard let clusterID = item.article.clusterID, let members = storyMembers[clusterID] else { return [] }
        var bySource: [Int64: ArticleItem] = [:]
        for member in members where member.article.sourceID != item.article.sourceID {
            if let existing = bySource[member.article.sourceID], existing.article.publishedAt >= member.article.publishedAt { continue }
            bySource[member.article.sourceID] = member
        }
        return bySource.values.sorted { $0.source.title.localizedCaseInsensitiveCompare($1.source.title) == .orderedAscending }
    }

    /// Screenshots von „Für dich“: `List` hält Überschriften oben fest, gescrollt läge die erste Karte halb darunter.
    private var hidesTopStories: Bool {
        #if DEBUG
        ScreenshotDemo.screen == "forYou"
        #else
        false
        #endif
    }

    private var subtitle: Text {
        if model.isFetching {
            Text("Wird aktualisiert …")
        } else if let generatedAt = briefing?.generatedAt {
            Text("\(Date.now, format: .dateTime.weekday(.wide).day().month(.wide)) · Stand \(generatedAt, format: .dateTime.hour().minute())")
        } else {
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let briefing, briefing.isEmpty {
            if model.isRefreshing {
                ContentUnavailableView {
                    Label("Dein Briefing wird vorbereitet", systemImage: "sun.horizon")
                } description: {
                    ProgressView()
                }
            } else {
                ContentUnavailableView {
                    Label("Gerade gibt es nichts Neues", systemImage: "cup.and.saucer")
                } description: {
                    Text("Neue Artikel erscheinen hier, sobald deine Quellen etwas veröffentlichen. Ältere findest du im Archiv.")
                } actions: {
                    if let error = model.refreshError {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Jetzt aktualisieren") {
                        Task { await model.refreshByUser() }
                    }
                }
            }
        }
    }

    private func expansion(for source: Source) -> Binding<Bool> {
        Binding {
            source.id.map(expandedSources.contains) ?? false
        } set: { isExpanded in
            guard let id = source.id else { return }
            if isExpanded { expandedSources.insert(id) } else { expandedSources.remove(id) }
        }
    }

    /// „heise: 18 weitere“ – Gruppen in der Reihenfolge ihres jeweils am besten bewerteten Artikels.
    static func groupedBySource(_ items: [BriefingItem]) -> [(source: Source, items: [BriefingItem])] {
        var order: [Int64] = []
        var groups: [Int64: (source: Source, items: [BriefingItem])] = [:]
        for item in items {
            let id = item.article.sourceID
            if groups[id] == nil {
                order.append(id)
                groups[id] = (item.source, [])
            }
            groups[id]?.items.append(item)
        }
        return order.compactMap { groups[$0] }
    }
}

/// Abschnittsüberschrift mit Symbol und einer Zeile Erklärung – damit die Bereiche klar unterscheidbar sind.
struct BriefingSectionHeader: View {
    @Environment(\.appDesign) private var design
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if design == .vivid {
                HStack(spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Vivid.gradient, in: .circle)
                    Text(title)
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(Color.primary)
                }
            } else {
                Label {
                    Text(title).foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(.tint)
                }
                .font(.title3.weight(.bold))
            }
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

/// Hinterlegte Karte für „Das Wichtigste“.
struct TopStoryCard: View {
    var isSelected = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        shape
            .fill(.tint.opacity(isSelected ? 0.18 : 0.08))
            .overlay { if isSelected { shape.strokeBorder(.tint, lineWidth: 2) } }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
    }
}

enum BriefingCard {
    case topStory
    case vivid
}

/// Zeile auf einer Karte. Die Karte zeigt die Auswahl selbst: Die blaue Standard-Auswahl fehlt unter einem
/// eigenen Zeilenhintergrund, SwiftUI stellte die Schrift aber trotzdem auf Weiß – unlesbar auf der hellen Karte.
/// Nur nebeneinander (iPad); zusammengeklappt öffnet ein Tipp den Reader, dort gibt es keine sichtbare Auswahl.
private struct BriefingCardRow: ViewModifier {
    @Environment(\.isSplitExpanded) private var isSplitExpanded
    let card: BriefingCard?
    let isSelected: Bool

    func body(content: Content) -> some View {
        if let card {
            let showsSelection = isSelected && isSplitExpanded
            content
                .foregroundStyle(Color.primary)
                .listRowBackground(Group {
                    switch card {
                    case .topStory: TopStoryCard(isSelected: showsSelection)
                    case .vivid: VividRowCard(isSelected: showsSelection)
                    }
                })
        } else {
            content
        }
    }
}

/// Ruhig: großer Titel mit Datum. Lebendig: kleiner Titel – die Begrüßungskarte übernimmt.
private struct BriefingTitleStyle: ViewModifier {
    let design: AppDesign
    let subtitle: Text

    func body(content: Content) -> some View {
        if design == .vivid {
            content.navigationBarTitleDisplayMode(.inline)
        } else {
            content.navigationSubtitle(subtitle)
        }
    }
}
