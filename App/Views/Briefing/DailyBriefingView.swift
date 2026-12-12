import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Der Reiter „Tageslage“: die wichtigsten Storys als ruhiger Lesetext – je Story Überschrift und Zusammenfassung,
/// die Quelle nur klein darunter. Im Urlaub danach „Vor Ort“. Ein Tipp auf eine Story öffnet den Artikel.
/// Eine Seite statt einer Liste: Die Texte entstehen Wort für Wort und dürfen dabei wachsen, ohne dass
/// Zeilen übereinanderrutschen.
struct DailyBriefingView: View {
    @Environment(AppModel.self) private var model
    @State private var briefing: Briefing?
    @State private var selection: Int64?
    let openSettings: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let briefing, !briefing.topStories.isEmpty {
                        header(briefing)
                        stories(briefing.topStories)
                        ForEach(model.tripDestinations) { destination in
                            let items = briefing.travel.filter { model.tripDestination(of: $0)?.id == destination.id }
                            if !items.isEmpty {
                                travel(items, destination: destination)
                            }
                        }
                        DailyBriefingNote()
                            .padding(.top, 8)
                            .padding(.bottom, 32)
                    }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Tageslage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Einstellungen", systemImage: "gearshape", action: openSettings)
                }
            }
            .refreshable { await model.refreshByUser() }
            .overlay { emptyState }
            .observing(model.database.observeBriefing) { briefing = $0 }
            .modifier(TravelTranslation(articles: briefing?.travel.map(\.article) ?? []))
            .navigationDestination(item: $selection) { id in
                ReaderView(articleID: id)
                    .id(id)
            }
            .onAppear { model.prepareDailyBriefing() }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if briefing?.topStories.isEmpty ?? false {
            ContentUnavailableView(
                "Noch keine Tageslage",
                systemImage: "text.quote",
                description: Text("Sobald dein Briefing da ist, stehen hier die wichtigsten Storys, kurz zusammengefasst.")
            )
        }
    }

    private func header(_ briefing: Briefing) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Die Tageslage")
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

    private func travel(_ items: [BriefingItem], destination: Catalog.Destination) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label {
                Text("Vor Ort · \(destination.name())")
            } icon: {
                Image(systemName: "airplane")
            }
            .font(.title2.bold())
            .padding(.top, 36)
            .padding(.bottom, 4)
            TravelNote(articles: items.map(\.article), destination: destination)
                .padding(.bottom, 20)
            stories(items)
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
