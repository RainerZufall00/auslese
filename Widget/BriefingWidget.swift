import Storage
import SwiftUI
import WidgetKit

@main
struct BriefingWidgetBundle: WidgetBundle {
    var body: some Widget {
        BriefingWidget()
    }
}

struct BriefingWidget: Widget {
    static let kind = "BriefingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: BriefingProvider()) { entry in
            BriefingWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Briefing")
        .description("Das Wichtigste und deine Auswahl – ruhig, ohne Zähler.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct BriefingEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?
}

struct BriefingProvider: TimelineProvider {
    func placeholder(in context: Context) -> BriefingEntry {
        BriefingEntry(date: .now, snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (BriefingEntry) -> Void) {
        completion(BriefingEntry(date: .now, snapshot: WidgetSnapshot.read() ?? (context.isPreview ? .placeholder : nil)))
    }

    /// Die App lädt das Widget neu, sobald sich das Briefing ändert. Der halbstündliche Termin hält
    /// nur die relativen Zeitangaben frisch.
    func getTimeline(in context: Context, completion: @escaping (Timeline<BriefingEntry>) -> Void) {
        let entry = BriefingEntry(date: .now, snapshot: WidgetSnapshot.read())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

// MARK: - Darstellung

private let accent = Color(red: 0.23, green: 0.44, blue: 0.56)

enum DeepLink {
    static func article(_ id: Int64) -> URL {
        URL(string: "nextgenrss://article/\(id)")!
    }
}

struct BriefingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BriefingEntry

    var body: some View {
        if let snapshot = entry.snapshot, !snapshot.items(limit: 1).isEmpty {
            switch family {
            case .systemSmall: small(snapshot)
            case .accessoryRectangular: rectangular(snapshot)
            default: list(snapshot, count: family == .systemLarge ? 6 : 3)
            }
        } else {
            empty
        }
    }

    private func small(_ snapshot: WidgetSnapshot) -> some View {
        let item = snapshot.items(limit: 1)[0]
        return VStack(alignment: .leading, spacing: 6) {
            header(compact: true)
            Spacer(minLength: 0)
            ItemView(item: item, titleLines: 4)
        }
        .widgetURL(DeepLink.article(item.articleID))
    }

    private func rectangular(_ snapshot: WidgetSnapshot) -> some View {
        let item = snapshot.items(limit: 1)[0]
        return VStack(alignment: .leading, spacing: 1) {
            Text(item.source).font(.caption2.weight(.semibold)).widgetAccentable()
            Text(item.title).font(.caption).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(DeepLink.article(item.articleID))
    }

    private func list(_ snapshot: WidgetSnapshot, count: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 7) {
            header(compact: false)
            ForEach(snapshot.items(limit: count)) { item in
                Link(destination: DeepLink.article(item.articleID)) {
                    ItemView(item: item, titleLines: 2)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "sun.horizon.fill")
                .foregroundStyle(accent)
            Text("Briefing")
                .fontWeight(.semibold)
            if !compact {
                Spacer()
                Text(entry.date, format: .dateTime.weekday(.wide).day().month(.abbreviated))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            header(compact: true)
            Spacer(minLength: 0)
            Text("Öffne die App, um dein Briefing vorzubereiten.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ItemView: View {
    let item: WidgetSnapshot.Item
    let titleLines: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(item.source)
                    .fontWeight(.medium)
                    .foregroundStyle(accent)
                if item.isPaywalled {
                    Image(systemName: "lock.fill").imageScale(.small)
                }
                if item.clusterSize > 1 {
                    Text("· +\(item.clusterSize - 1)")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(titleLines)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension WidgetSnapshot {
    static let placeholder = WidgetSnapshot(
        generatedAt: .now,
        topStories: [
            Item(articleID: 1, title: "Bundestag beschließt Haushalt nach langer Debatte", source: "tagesschau", publishedAt: .now, clusterSize: 4),
            Item(articleID: 2, title: "Neue S-Bahnen für Stuttgart ab 2034", source: "SWR Aktuell", publishedAt: .now),
        ],
        forYou: [
            Item(articleID: 3, title: "Proxmox unterstützt jetzt offiziell ARM", source: "selfh.st", publishedAt: .now),
            Item(articleID: 4, title: "E-Auto oder Verbrenner: Was kostet wirklich mehr?", source: "heise online", publishedAt: .now, isPaywalled: true),
        ]
    )
}

#Preview(as: .systemMedium) {
    BriefingWidget()
} timeline: {
    BriefingEntry(date: .now, snapshot: .placeholder)
}
