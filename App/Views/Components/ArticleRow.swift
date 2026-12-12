import Intelligence
import Storage
import SwiftUI

/// Eine Artikelzeile – ruhig, ohne Zähler oder Badges. Gelesenes tritt zurück.
struct ArticleRow: View {
    @Environment(\.appDesign) private var design

    enum Style {
        case prominent
        case regular
        case compact
        /// Kachel im Magazin-Raster (iPad): Bild oben über die ganze Breite statt daneben.
        case card
    }

    let article: Article
    let source: Source
    var style: Style = .regular
    /// Anzahl Quellen, die über dieselbe Geschichte berichten.
    var clusterSize: Int = 1
    /// „Warum sehe ich das?“ – direkt unter dem Artikel, nur im Briefing.
    var reason: BriefingReason?
    /// Dieselbe Geschichte bei anderen Quellen, je Quelle ein Artikel.
    var related: [ArticleItem] = []
    var openRelated: (Int64) -> Void = { _ in }
    /// Tageslage: Zusammenfassung statt Anriss.
    var summary: DailySummary?
    /// Übersetzte Überschrift (Urlaubsmodus, siehe `TravelTranslation`).
    var translatedTitle: String?

    var body: some View {
        Group {
            if style == .card {
                VStack(alignment: .leading, spacing: 10) {
                    if let imageURL = article.imageURL {
                        Banner(url: imageURL, cornerRadius: design == .vivid ? 16 : 10)
                    }
                    text
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    text
                    if style != .compact, let imageURL = article.imageURL {
                        Thumbnail(url: imageURL, size: style == .prominent ? 84 : (design == .vivid ? 76 : 64), cornerRadius: design == .vivid ? 16 : 10)
                    }
                }
            }
        }
        .padding(.vertical, style == .prominent ? 6 : 2)
        .opacity(article.isRead || article.isSponsored ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            meta
            Text(translatedTitle ?? article.title)
                .font(titleFont)
                .foregroundStyle(.primary)
                .lineLimit(style == .compact ? 2 : 4)
            if let summary {
                DailySummaryText(summary: summary)
                    .padding(.top, 2)
            } else if style != .compact, let excerpt = article.excerpt, excerpt != article.title {
                Text(excerpt)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(style == .prominent ? 3 : 2)
            }
            if let reason {
                Label {
                    reason.text(sourceTitle: source.title)
                } icon: {
                    Image(systemName: reason.symbol).foregroundStyle(.tint)
                }
                .labelStyle(.compact)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, design == .vivid ? 10 : 0)
                .padding(.vertical, design == .vivid ? 4 : 0)
                .background(design == .vivid ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.clear), in: .capsule)
                .padding(.top, 2)
            }
            if !related.isEmpty {
                RelatedSources(items: related, open: openRelated)
            } else if reason == nil, clusterSize > 1 {
                Label {
                    if clusterSize == 2 {
                        Text("+1 Quelle")
                    } else {
                        Text("+\(clusterSize - 1) Quellen")
                    }
                } icon: {
                    Image(systemName: "square.stack")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.tint)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var meta: some View {
        HStack(spacing: 4) {
            if design == .vivid {
                Circle()
                    .fill(Vivid.color(forSource: source.title))
                    .frame(width: 7, height: 7)
                Text(source.title)
                    .fontWeight(.semibold)
                    .foregroundStyle(Vivid.color(forSource: source.title))
            } else {
                Text(source.title)
                    .fontWeight(.medium)
            }
            Text("·")
            Text(article.publishedAt, format: .relative(presentation: .named))
            if article.isLocked(in: source) {
                Image(systemName: "lock.fill")
                    .imageScale(.small)
                    .accessibilityLabel("Bezahlartikel")
            }
            if article.isSponsored {
                Text("Anzeige")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(.secondary.opacity(0.5)))
            }
            if article.isSaved {
                Image(systemName: "bookmark.fill")
                    .accessibilityLabel("Gemerkt")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var titleFont: Font {
        switch style {
        case .prominent: .title3.weight(.semibold)
        case .regular, .card: .headline
        case .compact: .subheadline.weight(.medium)
        }
    }
}

/// „Auch bei: SPIEGEL · ZEIT · heise“ – ein Tipp öffnet den Artikel der jeweiligen Quelle.
/// Die Chips brechen um statt seitlich zu scrollen: In einer antippbaren Listenzeile
/// kämen sich Wischen und Antippen sonst in die Quere.
private struct RelatedSources: View {
    static let maxChips = 5

    let items: [ArticleItem]
    let open: (Int64) -> Void

    var body: some View {
        FlowLayout(spacing: 6) {
            Text("Auch bei")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minHeight: 22)
            ForEach(items.prefix(Self.maxChips)) { item in
                Button {
                    open(item.id)
                } label: {
                    Text(item.source.title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        // Auch in einer ausgewählten Karte (siehe `BriefingCardRow`) in der Akzentfarbe.
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.mini)
                .accessibilityHint(Text(item.article.title))
            }
            if items.count > Self.maxChips {
                Text("+\(items.count - Self.maxChips)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 22)
            }
        }
        .padding(.top, 2)
    }
}

/// Ordnet Ansichten nebeneinander an und bricht um, wenn die Zeile voll ist.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            row.sizes.append(size)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

private struct Thumbnail: View {
    let url: URL
    let size: CGFloat
    var cornerRadius: CGFloat = 10

    var body: some View {
        // Doppelte Kantenlänge: Querformat-Bilder füllen das Quadrat über die kurze Seite.
        RemoteImage(url: url, maxSize: size * 2)
            .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}

/// Bild über die ganze Breite einer Kachel, flach (2:1), damit der Titel die Kachel trägt.
private struct Banner: View {
    let url: URL
    var cornerRadius: CGFloat = 10

    var body: some View {
        Color.clear
            .aspectRatio(2, contentMode: .fit)
            .overlay { RemoteImage(url: url, maxSize: 480) }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .accessibilityHidden(true)
    }
}

/// Kontextmenü, das in allen Listen gleich aussieht.
struct ArticleContextMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let article: Article
    /// „Warum sehe ich das?“ – nur für Einträge im Briefing.
    var reason: Text? = nil

    var body: some View {
        if let reason {
            Section("Warum sehe ich das?") {
                Label { reason } icon: { Image(systemName: "info.circle") }
            }
        }
        Section {
            Button {
                Task { await model.giveFeedback(on: article, moreLikeThis: true) }
            } label: {
                Label("Mehr davon", systemImage: "hand.thumbsup")
            }
            Button {
                Task { await model.giveFeedback(on: article, moreLikeThis: false) }
            } label: {
                Label("Weniger davon", systemImage: "hand.thumbsdown")
            }
        }
        Button {
            Task { await model.toggleSaved(article) }
        } label: {
            if article.isSaved {
                Label("Nicht mehr merken", systemImage: "bookmark.slash")
            } else {
                Label("Merken", systemImage: "bookmark")
            }
        }
        if let url = article.url {
            ShareLink(item: url) {
                Label("Teilen", systemImage: "square.and.arrow.up")
            }
            .simultaneousGesture(TapGesture().onEnded { model.didShare(article) })
            Button {
                openURL(url)
            } label: {
                Label("Original öffnen", systemImage: "globe")
            }
        }
    }
}
