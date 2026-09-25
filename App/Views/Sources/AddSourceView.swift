import FeedCore
import Storage
import SwiftUI

/// Beliebige URL einfügen → Feed automatisch finden. Oder aus dem Katalog wählen.
struct AddSourceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                DiscoverySection { dismiss() }

                Section {
                    NavigationLink {
                        CatalogBrowserView(
                            title: "Katalog",
                            groups: model.catalog.interests.map {
                                CatalogGroup(id: $0.id, title: $0.title, symbol: $0.symbol ?? "square.grid.2x2", sources: $0.sources)
                            }
                        )
                    } label: {
                        Label("Aus dem Katalog", systemImage: "books.vertical")
                    }
                    NavigationLink {
                        RegionCatalogView()
                    } label: {
                        Label("Regionale Quellen", systemImage: "mappin.and.ellipse")
                    }
                    OPMLImportButton()
                }
            }
            .navigationTitle("Quelle hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .inAppBrowserHost()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
        }
    }
}

/// Eingabefeld mit Feed-Suche und Ergebnisliste.
struct DiscoverySection: View {
    @Environment(AppModel.self) private var model
    var header: LocalizedStringKey?
    var onSubscribed: () -> Void = {}

    @State private var input = ""
    @State private var results: [DiscoveredFeed] = []
    @State private var isSearching = false
    @State private var error: String?
    @State private var asOverview = false
    @State private var subscribing: URL?
    @State private var subscribed: Set<URL> = []

    var body: some View {
        Section {
            HStack {
                TextField("Website, Feed, YouTube, Mastodon …", text: $input)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(search)
                if isSearching {
                    ProgressView()
                } else {
                    Button("Suchen", action: search)
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        } header: {
            if let header { Text(header) }
        } footer: {
            if let error {
                Text(error).foregroundStyle(.red)
            } else {
                Text("Die App sucht selbst nach dem passenden Feed – auch für YouTube-Kanäle, Mastodon- und Bluesky-Profile oder Subreddits.")
            }
        }

        if !results.isEmpty {
            Section {
                Toggle("Als Überblicksquelle", isOn: $asOverview)
                ForEach(results) { feed in
                    Button {
                        subscribe(feed)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feed.title).foregroundStyle(.primary)
                                Text(feed.feedURL.absoluteString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if subscribing == feed.feedURL {
                                ProgressView()
                            } else if subscribed.contains(feed.feedURL) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                            }
                        }
                    }
                    .disabled(subscribing != nil || subscribed.contains(feed.feedURL))
                }
            } header: {
                Text("Gefunden")
            } footer: {
                Text(asOverview ? SourceRole.overview.explanation : SourceRole.interest.explanation)
            }
        }
    }

    private func search() {
        let query = input
        isSearching = true
        error = nil
        results = []
        Task {
            defer { isSearching = false }
            do {
                results = try await model.discovery.discover(query)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func subscribe(_ feed: DiscoveredFeed) {
        subscribing = feed.feedURL
        Task {
            defer { subscribing = nil }
            do {
                try await model.subscribe(to: feed.feedURL, title: feed.title, role: asOverview ? .overview : .interest)
                subscribed.insert(feed.feedURL)
                onSubscribed()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct CatalogGroup: Identifiable {
    var id: String
    var title: String
    var symbol: String
    var sources: [Catalog.CatalogSource]
}

struct CatalogBrowserView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let groups: [CatalogGroup]
    @State private var subscribed: Set<URL> = []
    @State private var working: URL?

    var body: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.sources) { source in
                        HStack {
                            CatalogSourceLabel(source: source)
                            Spacer()
                            if subscribed.contains(source.feedURL) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Abonniert")
                            } else if working == source.feedURL {
                                ProgressView()
                            } else {
                                Button("Abonnieren", systemImage: "plus.circle.fill") { subscribe(source) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .disabled(working != nil)
                            }
                        }
                    }
                } header: {
                    Label(group.title, systemImage: group.symbol)
                }
            }
        }
        .navigationTitle(title)
        .task {
            do {
                for try await sources in model.database.observeSources() {
                    subscribed = Set(sources.map(\.feedURL))
                }
            } catch {}
        }
    }

    private func subscribe(_ source: Catalog.CatalogSource) {
        working = source.feedURL
        Task {
            try? await model.subscribe(to: source.feedURL, title: source.title, role: source.role)
            working = nil
        }
    }
}

/// Regionen nach Bundesland; eine Stadt zeigt auch die Quellen ihres Landes.
struct RegionCatalogView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(model.catalog.topLevelRegions) { region in
                Section {
                    ForEach([region] + model.catalog.subregions(of: region)) { row in
                        NavigationLink(row.title) {
                            CatalogBrowserView(
                                title: row.title,
                                groups: [CatalogGroup(
                                    id: row.id,
                                    title: row.title,
                                    symbol: "mappin.and.ellipse",
                                    sources: model.catalog.sources(forRegion: row.id)
                                )]
                            )
                        }
                    }
                }
            }
        }
        .navigationTitle("Regionale Quellen")
    }
}

struct CatalogSourceLabel: View {
    let source: Catalog.CatalogSource

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source.title)
            HStack(spacing: 6) {
                if source.role == .overview {
                    Text(SourceRole.overview.title)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.tint.opacity(0.15), in: .capsule)
                        .foregroundStyle(.tint)
                }
                Text(source.language.uppercased())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
