import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Das Briefing auf dem iPad und dem aufgeklappten iPhone Duo: volle Breite, Kacheln im Raster statt einer Liste neben leerem Reader.
/// Ein Tipp öffnet den Reader im Vollbild (siehe `BriefingStack`). Inhalt und Reihenfolge wie in der Liste.
struct BriefingMagazine: View {
    @Environment(AppModel.self) private var model
    @Environment(\.appDesign) private var design
    let briefing: Briefing?
    let suggestions: [HygieneSuggestionItem]
    let related: (BriefingItem) -> [ArticleItem]
    let open: (Int64) -> Void
    let showAll: () -> Void
    /// Anker ganz oben, für „N neue Artikel“.
    let topID: String
    @State private var width: CGFloat = 0
    /// Aufgeklappte Quelle unter „Weitere“.
    @State private var expandedSource: Int64?

    nonisolated private static let margin: CGFloat = 24
    private static let spacing: CGFloat = 16
    /// Mindestbreite einer Kachel: iPad quer drei Spalten, hochkant zwei.
    private static let cardWidth: CGFloat = 320

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Color.clear.frame(height: 0).id(topID)

                if let briefing {
                    if design == .vivid, !briefing.isEmpty {
                        GreetingCard(generatedAt: briefing.generatedAt, isRefreshing: model.isFetching)
                    }

                    if !briefing.topStories.isEmpty {
                        section {
                            if model.isDailyBriefingActive {
                                // Tageslage: Text statt großer Bilder, zwei Spalten auf Lesebreite.
                                grid(briefing.topStories, minWidth: 420) { card($0, style: .regular, showsReason: true, isTopStory: true, summarized: true) }
                                DailyBriefingNote()
                            } else {
                                topStories(briefing.topStories)
                            }
                        } header: {
                            BriefingSectionHeader.topStories(daily: model.isDailyBriefingActive)
                        }
                    }

                    if !briefing.travel.isEmpty {
                        section {
                            grid(briefing.travel, minWidth: 420) { card($0, style: .regular, showsReason: true, summarized: model.isDailyBriefingActive) }
                            TravelNote(items: briefing.travel)
                        } header: {
                            BriefingSectionHeader.travel(destination: model.tripDestination?.name())
                        }
                        .modifier(TravelTranslation(items: briefing.travel))
                    }

                    if model.hasFinishedTrip {
                        TripEndedRow()
                            .padding(16)
                            .frame(maxWidth: 520, alignment: .topLeading)
                            .background(.background.secondary, in: cardShape)
                    }

                    if !suggestions.isEmpty {
                        section {
                            grid(suggestions, minWidth: 360) { item in
                                HygieneSuggestionRow(item: item)
                                    .padding(16)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                    .background(.background.secondary, in: cardShape)
                            }
                        } header: {
                            BriefingSectionHeader(title: "Aufräumen", systemImage: "checklist")
                        }
                    }

                    if !briefing.forYou.isEmpty {
                        section {
                            grid(briefing.forYou) { card($0, style: .card, showsReason: true) }
                        } header: {
                            BriefingSectionHeader(
                                title: "Für dich",
                                subtitle: "Ausgewählt nach dem, was dich interessiert",
                                systemImage: "sparkles"
                            )
                        }
                    }

                    if !briefing.more.isEmpty {
                        section {
                            more(briefing.more)
                        } header: {
                            BriefingSectionHeader(title: "Weitere", subtitle: "Der Rest, nach Quelle gebündelt", systemImage: "tray")
                        }
                    }

                    if !briefing.isEmpty {
                        Button(action: showAll) {
                            Label("Alle aktuellen Artikel auf einen Blick", systemImage: "list.bullet")
                                .frame(maxWidth: 360)
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, Self.margin)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * Self.margin } action: { width = $0 }
        }
    }

    // MARK: - Das Wichtigste

    /// Lebendig: die wichtigste Geschichte groß, daneben zwei kleinere, der Rest in einer Reihe darunter.
    /// Ruhig: getönte Kacheln im Raster.
    @ViewBuilder
    private func topStories(_ stories: [BriefingItem]) -> some View {
        if design == .vivid, let lead = stories.first {
            let side = Array(stories.dropFirst().prefix(2))
            let rest = Array(stories.dropFirst(3))
            let leadHeight: CGFloat = 400
            VStack(spacing: Self.spacing) {
                HStack(spacing: Self.spacing) {
                    poster(lead, height: leadHeight)
                        .frame(width: side.isEmpty ? nil : max(width * 0.62, 0))
                    if !side.isEmpty {
                        VStack(spacing: Self.spacing) {
                            ForEach(side) { poster($0, height: (leadHeight - Self.spacing) / 2, isCompact: true) }
                        }
                    }
                }
                if !rest.isEmpty {
                    HStack(spacing: Self.spacing) {
                        ForEach(rest) { poster($0, height: 200, isCompact: true) }
                    }
                }
            }
        } else {
            grid(stories) { card($0, style: .card, showsReason: true, isTopStory: true) }
        }
    }

    private func poster(_ item: BriefingItem, height: CGFloat, isCompact: Bool = false) -> some View {
        TopStoryPoster(item: item, related: related(item), open: open, height: height, isCompact: isCompact)
            .hoverEffect(.lift)
            .onAppear { model.noteImpression(of: item.article) }
            .contextMenu {
                ArticleContextMenu(article: item.article, reason: item.reason?.text(sourceTitle: item.source.title))
            }
    }

    // MARK: - Weitere

    /// „heise: 18 weitere“ als Kapseln; ein Tipp klappt die Artikel der Quelle darunter auf.
    @ViewBuilder
    private func more(_ items: [BriefingItem]) -> some View {
        let groups = BriefingView.groupedBySource(items)
        VStack(alignment: .leading, spacing: Self.spacing) {
            FlowLayout(spacing: 8) {
                ForEach(groups, id: \.source.id) { group in
                    let isExpanded = expandedSource == group.source.id
                    Button {
                        withAnimation(.snappy) { expandedSource = isExpanded ? nil : group.source.id }
                    } label: {
                        HStack(spacing: 6) {
                            Text(group.source.title).fontWeight(.semibold)
                            Text("\(group.items.count) weitere").foregroundStyle(.secondary)
                            Image(systemName: "chevron.down")
                                .imageScale(.small)
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(isExpanded ? .accentColor : .primary)
                    .accessibilityAddTraits(isExpanded ? .isSelected : [])
                }
            }
            if let expandedSource, let group = groups.first(where: { $0.source.id == expandedSource }) {
                grid(group.items, minWidth: 260) { card($0, style: .compact, showsReason: false) }
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Bausteine

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: design == .vivid ? 22 : 16, style: .continuous)
    }

    private func card(_ item: BriefingItem, style: ArticleRow.Style, showsReason: Bool, isTopStory: Bool = false, summarized: Bool = false) -> some View {
        ArticleRow(
            article: item.article,
            source: item.source,
            style: style,
            clusterSize: item.briefingEntry.clusterSize,
            reason: showsReason ? item.reason : nil,
            related: showsReason ? related(item) : [],
            openRelated: open,
            summary: summarized ? DailySummary.of(item, drafts: model.summaryDrafts) : nil,
            translatedTitle: model.translatedTitles[item.id]
        )
        .padding(style == .compact ? 12 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isTopStory ? AnyShapeStyle(.tint.opacity(0.08)) : AnyShapeStyle(.background.secondary), in: cardShape)
        .contentShape(.hoverEffect, cardShape)
        .hoverEffect(.highlight)
        .contentShape(cardShape)
        .onTapGesture { open(item.id) }
        .accessibilityAddTraits(.isButton)
        .id(item.id)
        .onAppear { model.noteImpression(of: item.article) }
        .contextMenu {
            ArticleContextMenu(article: item.article, reason: showsReason ? item.reason?.text(sourceTitle: item.source.title) : nil)
        }
    }

    /// Kacheln in Reihen gleicher Höhe; die Spaltenzahl richtet sich nach der Breite.
    private func grid<Item: Identifiable, Cell: View>(
        _ items: [Item],
        minWidth: CGFloat = cardWidth,
        @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        // Mindestens zwei: Das aufgeklappte iPhone Duo (621 pt nutzbar) bliebe sonst einspaltig – mit riesigen Bildern.
        let columns = max(2, Int((width + Self.spacing) / (minWidth + Self.spacing)))
        let rows = stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
        return VStack(spacing: Self.spacing) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: Self.spacing) {
                    ForEach(rows[index]) { cell($0) }
                    ForEach(0..<(columns - rows[index].count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func section<Content: View, Header: View>(
        @ViewBuilder content: () -> Content,
        @ViewBuilder header: () -> Header
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header()
            content()
        }
    }
}
