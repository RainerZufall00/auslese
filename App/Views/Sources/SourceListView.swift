import FeedCore
import Storage
import SwiftUI

/// Einstellungen → Quellen: alle Abos nach Thema, zum Bearbeiten, Hinzufügen und Entfolgen.
struct SourceListView: View {
    @Environment(AppModel.self) private var model
    @State private var sources: [Source] = []
    @State private var editing: Source?
    @State private var isAddingSource = false

    var body: some View {
        List {
            ForEach(model.orderedCategories(of: sources), id: \.self) { category in
                section(Text(model.categoryTitle(category)), sources.filter { $0.category == category })
            }
            section(Text("Ohne Thema"), sources.filter { $0.category == nil })

            Section {
                OPMLImportButton()
                OPMLExportButton()
            } header: {
                Text("Abonnements übertragen")
            }
        }
        .navigationTitle("Quellen")
        .overlay {
            if sources.isEmpty {
                ContentUnavailableView {
                    Label("Noch keine Quellen", systemImage: "dot.radiowaves.up.forward")
                } actions: {
                    Button("Quelle hinzufügen") { isAddingSource = true }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Quelle hinzufügen", systemImage: "plus") { isAddingSource = true }
            }
        }
        .sheet(isPresented: $isAddingSource) {
            AddSourceView()
        }
        .sheet(item: $editing) { source in
            NavigationStack { SourceSettingsView(source: source) }
                .inAppBrowserHost()
        }
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    self.sources = sources
                }
            } catch {}
        }
    }

    @ViewBuilder
    private func section(_ title: Text, _ matching: [Source]) -> some View {
        if !matching.isEmpty {
            Section {
                ForEach(matching) { source in
                    Button { editing = source } label: {
                        SourceLabel(source: source)
                    }
                    .tint(.primary)
                }
            } header: {
                title
            }
        }
    }
}

private struct SourceLabel: View {
    let source: Source

    var body: some View {
        HStack {
            Text(source.title)
                .lineLimit(1)
            Spacer()
            if source.role == .overview {
                Image(systemName: "newspaper")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                    .accessibilityLabel("Überblicksquelle")
            }
            if source.mode == .highlights {
                Image(systemName: "star")
                    .foregroundStyle(.secondary)
                    .imageScale(.small)
                    .accessibilityLabel("Nur Highlights")
            }
            if let symbol = source.health.symbol, source.health != .stale {
                Image(systemName: symbol)
                    .foregroundStyle(source.health.tint)
                    .imageScale(.small)
                    .accessibilityLabel(Text(source.health.title))
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }
}
