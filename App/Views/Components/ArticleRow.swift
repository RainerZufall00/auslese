import Storage
import SwiftUI

/// Eine Artikelzeile – ruhig, ohne Zähler oder Badges. Gelesenes tritt zurück.
struct ArticleRow: View {
    enum Style {
        case prominent
        case regular
        case compact
    }

    let article: Article
    let source: Source
    var style: Style = .regular
    /// Anzahl Quellen, die über dieselbe Geschichte berichten.
    var clusterSize: Int = 1

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                meta
                Text(article.title)
                    .font(titleFont)
                    .foregroundStyle(.primary)
                    .lineLimit(style == .compact ? 2 : 4)
                if style != .compact, let excerpt = article.excerpt, excerpt != article.title {
                    Text(excerpt)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(style == .prominent ? 3 : 2)
                }
                if clusterSize > 1 {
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

            if style != .compact, let imageURL = article.imageURL {
                Thumbnail(url: imageURL, size: style == .prominent ? 84 : 64)
            }
        }
        .padding(.vertical, style == .prominent ? 6 : 2)
        .opacity(article.isRead || article.isSponsored ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }

    private var meta: some View {
        HStack(spacing: 4) {
            Text(source.title)
                .fontWeight(.medium)
            Text("·")
            Text(article.publishedAt, format: .relative(presentation: .named))
            if article.isPaywalled && !source.hasSubscription {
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
        case .regular: .headline
        case .compact: .subheadline.weight(.medium)
        }
    }
}

private struct Thumbnail: View {
    let url: URL
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 10))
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
                openURL(url, prefersInApp: true)
            } label: {
                Label("Im Browser öffnen", systemImage: "safari")
            }
        }
    }
}
