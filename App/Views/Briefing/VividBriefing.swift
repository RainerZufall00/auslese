import Intelligence
import Storage
import SwiftUI

/// Begrüßung zur Tageszeit – der Auftakt des lebendigen Briefings.
struct GreetingCard: View {
    let generatedAt: Date?
    let isRefreshing: Bool

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 6) {
                Text(Vivid.greeting(at: context.date))
                    .font(.largeTitle.weight(.heavy))
                Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.headline)
                    .opacity(0.9)
                Group {
                    if isRefreshing {
                        Label("Wird aktualisiert …", systemImage: "arrow.triangle.2.circlepath")
                    } else if let generatedAt {
                        Label("Stand \(generatedAt, format: .dateTime.hour().minute())", systemImage: "clock")
                    }
                }
                .labelStyle(.compact)
                .font(.footnote.weight(.medium))
                .opacity(0.85)
                .padding(.top, 2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
            .background {
                ZStack(alignment: .topTrailing) {
                    LinearGradient(colors: Vivid.sky(at: context.date), startPoint: .topLeading, endPoint: .bottomTrailing)
                    // Eine angedeutete Sonne, damit die Karte nicht nur Fläche ist.
                    Circle()
                        .fill(.white.opacity(0.18))
                        .frame(width: 180, height: 180)
                        .offset(x: 50, y: -60)
                    Circle()
                        .fill(.white.opacity(0.12))
                        .frame(width: 90, height: 90)
                        .offset(x: -40, y: 50)
                }
            }
            .clipShape(.rect(cornerRadius: 28, style: .continuous))
            .shadow(color: Vivid.pink.opacity(0.25), radius: 16, y: 8)
        }
    }
}

/// „Das Wichtigste“ als große Bildkarten zum Durchwischen.
struct TopStoryCarousel: View {
    let items: [BriefingItem]
    let related: (BriefingItem) -> [ArticleItem]
    let open: (Int64) -> Void
    let appeared: (BriefingItem) -> Void

    private static let shadowRoom: CGFloat = 24

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(items) { item in
                    TopStoryPoster(item: item, related: related(item), open: open)
                        .containerRelativeFrame(.horizontal) { width, _ in min(width - 48, 520) }
                        .onAppear { appeared(item) }
                        .contextMenu {
                            ArticleContextMenu(article: item.article, reason: item.reason?.text(sourceTitle: item.source.title))
                        }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, Self.shadowRoom)
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        // Bewusst beschnitten: Auf dem iPhone Duo liegen Statusleiste und Tabs rechts neben dem sicheren Bereich,
        // die Karten dürfen dort nicht darunter hindurchlaufen. Oben und unten bleibt Platz für den Schatten.
        .padding(.vertical, -Self.shadowRoom)
    }
}

/// Bildkarte einer Top-Story – im Karussell (iPhone) und im Magazin-Raster (iPad).
struct TopStoryPoster: View {
    let item: BriefingItem
    let related: [ArticleItem]
    let open: (Int64) -> Void
    var height: CGFloat = 380
    /// Kleinere Kachel neben der Hauptgeschichte: kleinere Schrift, ohne „Auch bei“.
    var isCompact = false

    private var sourceColor: Color { Vivid.color(forSource: item.source.title) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            backdrop
            LinearGradient(colors: [.clear, .black.opacity(0.25), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(item.source.title)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(sourceColor, in: .capsule)
                    Text(item.article.publishedAt, format: .relative(presentation: .named))
                        .font(.caption.weight(.medium))
                        .opacity(0.85)
                }
                Text(item.article.title)
                    .font(isCompact ? .headline.weight(.bold) : .title2.weight(.bold))
                    .lineLimit(isCompact ? 3 : 4)
                    .multilineTextAlignment(.leading)
                if let reason = item.reason {
                    Label {
                        reason.text(sourceTitle: item.source.title)
                    } icon: {
                        Image(systemName: reason.symbol)
                    }
                    .labelStyle(.compact)
                    .font(.footnote.weight(.medium))
                    .opacity(0.9)
                }
                if !isCompact, !related.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(related.prefix(3)) { sibling in
                            Button(sibling.source.title) { open(sibling.id) }
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.white.opacity(0.2), in: .capsule)
                                .buttonStyle(.plain)
                        }
                        if related.count > 3 {
                            Text("+\(related.count - 3)").font(.caption.weight(.semibold)).opacity(0.85)
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(isCompact ? 16 : 20)
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
        .contentShape(.rect(cornerRadius: 28))
        .onTapGesture { open(item.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var backdrop: some View {
        let fallback = LinearGradient(colors: [sourceColor, sourceColor.opacity(0.55), Vivid.violet],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
        if let url = item.article.imageURL {
            Color.clear.overlay {
                RemoteImage(url: url, maxSize: 500) { fallback }
            }
            .clipped()
        } else {
            fallback
        }
    }
}

/// Karte hinter den Einträgen von „Für dich“.
struct VividRowCard: View {
    var isSelected = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        shape
            .fill(.background.secondary)
            .overlay {
                if isSelected {
                    shape.fill(.tint.opacity(0.12))
                    shape.strokeBorder(.tint, lineWidth: 2)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
    }
}
