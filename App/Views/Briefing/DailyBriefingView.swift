import FeedCore
import Intelligence
import Storage
import SwiftUI

/// „Kurz gefasst“: die Storys aus „Das Wichtigste“ als ruhiger Lesetext – je Story Überschrift und Zusammenfassung,
/// die Quelle nur klein darunter. Öffnet sich als Blatt über dem Briefing (bzw. über der Seite eines Reiseziels mit
/// dessen „Vor Ort“). Ein Tipp auf eine Story öffnet den Artikel.
/// Eine Seite statt einer Liste: Die Texte entstehen Wort für Wort und dürfen dabei wachsen, ohne dass
/// Zeilen übereinanderrutschen.
struct DailyBriefingView: View {
    enum Scope: Hashable {
        /// „Das Wichtigste“ – die Tageslage.
        case home
        /// „Das Wichtigste vor Ort“ an einem Reiseziel.
        case destination(Catalog.Destination)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var briefing: Briefing?
    @State private var selection: Int64?
    var scope: Scope = .home

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let briefing, !items(of: briefing).isEmpty {
                        header(briefing)
                        if case .destination(let destination) = scope {
                            TravelNote(articles: items(of: briefing).map(\.article), destination: destination)
                                .padding(.bottom, 20)
                        }
                        stories(items(of: briefing))
                        DailyBriefingNote()
                            .padding(.top, 28)
                            .padding(.bottom, 32)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Kurz gefasst")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .overlay { emptyState }
            .observing(model.database.observeBriefing) { briefing = $0 }
            .modifier(TravelTranslation(articles: briefing.map { items(of: $0).map(\.article) } ?? []))
            .navigationDestination(item: $selection) { id in
                ReaderView(articleID: id)
                    .id(id)
            }
            .onAppear { model.prepareDailyBriefing() }
        }
    }

    private func items(of briefing: Briefing) -> [BriefingItem] {
        switch scope {
        case .home: briefing.topStories
        case .destination(let destination): briefing.travel.filter { model.tripDestination(of: $0)?.id == destination.id }
        }
    }

    private var title: LocalizedStringKey {
        switch scope {
        case .home: "Die Tageslage"
        case .destination(let destination): "Vor Ort · \(destination.name())"
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if let briefing, items(of: briefing).isEmpty {
            ContentUnavailableView(
                "Noch keine Tageslage",
                systemImage: "text.quote",
                description: Text("Sobald dein Briefing da ist, stehen hier die wichtigsten Storys, kurz zusammengefasst.")
            )
        }
    }

    private func header(_ briefing: Briefing) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.largeTitle.bold())
            Text(dateLine(briefing.generatedAt))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private func dateLine(_ date: Date?) -> String {
        let date = date ?? .now
        let day = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let time = date.formatted(date: .omitted, time: .shortened)
        return String(localized: "\(day) · Stand \(time)")
    }

    private func stories(_ items: [BriefingItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if index > 0 { Divider().padding(.vertical, 20) }
            story(item)
        }
    }

    private func story(_ item: BriefingItem) -> some View {
        Button {
            selection = item.id
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.translatedTitles[item.id] ?? item.article.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                if let summary = DailySummary.of(item, drafts: model.summaryDrafts) {
                    DailySummaryText(summary: summary)
                }
                attribution(item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onAppear { model.noteImpression(of: item.article) }
        .contextMenu {
            ArticleContextMenu(article: item.article, reason: item.reason?.text(sourceTitle: item.source.title))
        }
    }

    /// Klein unter dem Text: woher die Story kommt und wie viele Quellen berichten.
    private func attribution(_ item: BriefingItem) -> some View {
        HStack(spacing: 4) {
            Text(item.source.title)
            if item.briefingEntry.clusterSize > 1 {
                Text("·")
                Text("\(item.briefingEntry.clusterSize) Quellen berichten")
            }
            Image(systemName: "chevron.forward")
                .imageScale(.small)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}
