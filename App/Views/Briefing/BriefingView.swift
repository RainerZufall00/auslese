import Storage
import SwiftUI

/// Das tägliche, begrenzte Briefing. Kein Ungelesen-Zähler – was nicht ins Limit passt, landet gebündelt in „Weitere“.
struct BriefingView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: Int64?
    @State private var briefing: Briefing?
    @State private var suggestions: [HygieneSuggestionItem] = []
    @State private var expandedSources: Set<Int64> = []

    var body: some View {
        List(selection: $selection) {
            if let briefing {
                if !briefing.topStories.isEmpty {
                    Section("Das Wichtigste") {
                        rows(briefing.topStories, style: .prominent)
                    }
                }

                if !suggestions.isEmpty {
                    Section("Aufräumen") {
                        ForEach(suggestions) { item in
                            HygieneSuggestionRow(item: item)
                        }
                    }
                }

                if !briefing.forYou.isEmpty {
                    Section("Für dich") {
                        rows(briefing.forYou, style: .regular)
                    }
                }

                if !briefing.more.isEmpty {
                    Section("Weitere") {
                        ForEach(groupedBySource(briefing.more), id: \.source.id) { group in
                            DisclosureGroup(isExpanded: expansion(for: group.source)) {
                                rows(group.items, style: .compact)
                            } label: {
                                LabeledContent(group.source.title) {
                                    Text("\(group.items.count) weitere")
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Briefing")
        .navigationSubtitle(subtitle)
        .refreshable { await model.refresh() }
        .overlay { emptyState }
        .task {
            do {
                for try await briefing in model.database.observeBriefing() {
                    self.briefing = briefing
                }
            } catch {}
        }
        .task {
            do {
                for try await suggestions in model.database.observePendingHygieneSuggestions() {
                    self.suggestions = suggestions
                }
            } catch {}
        }
    }

    private func rows(_ items: [BriefingItem], style: ArticleRow.Style) -> some View {
        ForEach(items) { item in
            ArticleRow(article: item.article, source: item.source, style: style, clusterSize: item.briefingEntry.clusterSize)
                .tag(item.id)
                .onAppear { model.noteImpression(of: item.article) }
                .contextMenu {
                    ArticleContextMenu(article: item.article, reason: item.reason?.text(sourceTitle: item.source.title))
                }
        }
    }

    private var subtitle: Text {
        if model.isRefreshing {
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
                        Task { await model.refresh() }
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
    private func groupedBySource(_ items: [BriefingItem]) -> [(source: Source, items: [BriefingItem])] {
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
