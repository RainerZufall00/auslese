import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Urlaubsmodus: ein oder mehrere Reiseziele und den Zeitraum wählen. Während der Reise (ab dem Tag vor der Abreise)
/// lässt sich oben im Briefing zwischen Zuhause und den Reisezielen umschalten, die Tageslage zeigt „Vor Ort“.
struct TripView: View {
    @Environment(AppModel.self) private var model
    @State private var destinationIDs: [String] = []
    @State private var firstDay = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @State private var lastDay = Calendar.current.date(byAdding: .day, value: 8, to: .now) ?? .now
    @State private var chosen: Set<URL> = []
    @State private var isEditing = false
    @State private var isWorking = false
    @State private var isConfirmingEnd = false

    var body: some View {
        Form {
            if let trip = model.trip, !isEditing {
                current(trip)
            } else {
                planning
            }
        }
        .navigationTitle("Urlaubsmodus")
        .disabled(isWorking)
        .overlay {
            if isWorking { ProgressView() }
        }
    }

    // MARK: Laufende oder geplante Reise

    @ViewBuilder
    private func current(_ trip: Trip) -> some View {
        Section {
            LabeledContent(model.tripDestinations.count == 1 ? "Reiseziel" : "Reiseziele", value: model.tripDestinationNames)
            DatePicker("Hinreise", selection: dayBinding(\.start), displayedComponents: .date)
            DatePicker("Rückreise", selection: dayBinding(\.lastDay), in: trip.start..., displayedComponents: .date)
        } footer: {
            Text(status(of: trip))
        }

        ForEach(model.tripDestinations) { destination in
            Section {
                ForEach(destination.sources.filter { trip.feedsByDestination[destination.id]?.contains($0.feedURL) ?? false }) { source in
                    SourceLine(source: source)
                }
                if let url = destination.advisoryURL {
                    Link(destination: url) {
                        Label("Reise- und Sicherheitshinweise", systemImage: "exclamationmark.shield")
                    }
                }
            } header: {
                Text(destination.name())
            }
        }

        Section {
            Button("Reiseziele und Quellen ändern", systemImage: "pencil") {
                destinationIDs = trip.destinations
                chosen = trip.feeds
                firstDay = trip.start
                lastDay = trip.lastDay
                isEditing = true
            }
        } footer: {
            Text("Die Reise- und Sicherheitshinweise kommen vom Auswärtigen Amt und öffnen die Website.")
        }

        Section {
            Button(trip.hasEnded(at: .now) ? "Reise abschließen" : "Urlaubsmodus beenden", role: .destructive) {
                if trip.addedFeeds.isEmpty {
                    finish(removingSources: false)
                } else {
                    isConfirmingEnd = true
                }
            }
            .confirmationDialog("Quellen vom Reiseziel", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
                Button("Quellen entfernen", role: .destructive) { finish(removingSources: true) }
                Button("Quellen behalten") { finish(removingSources: false) }
            } message: {
                Text("Die für die Reise abonnierten Quellen entfernen oder behalten? Behaltene erscheinen danach wie alle anderen im Briefing.")
            }
        }
    }

    private func status(of trip: Trip) -> String {
        if trip.hasEnded(at: .now) {
            return String(localized: "Die Reise ist vorbei.")
        }
        if trip.isActive(at: .now) {
            return String(localized: "Oben im Briefing kannst du jetzt zwischen Zuhause und dem Reiseziel umschalten.")
        }
        return String(localized: "Ab dem Tag vor der Abreise kannst du oben im Briefing zum Reiseziel umschalten.")
    }

    /// Ändert Hin- oder Rückreise der gespeicherten Reise; es zählen ganze Tage.
    private func dayBinding(_ keyPath: KeyPath<Trip, Date>) -> Binding<Date> {
        Binding {
            model.trip?[keyPath: keyPath] ?? .now
        } set: { day in
            guard let trip = model.trip else { return }
            let first = keyPath == \Trip.start ? day : trip.start
            let last = keyPath == \Trip.start ? max(day, trip.lastDay) : day
            model.configuration.trip = Trip(
                destinations: trip.destinations,
                firstDay: first,
                lastDay: last,
                feedsByDestination: trip.feedsByDestination,
                addedFeeds: trip.addedFeeds
            )
        }
    }

    private func finish(removingSources: Bool) {
        isWorking = true
        Task {
            await model.finishTrip(removingSources: removingSources)
            isWorking = false
        }
    }

    // MARK: Neue Reise oder Reise ändern

    private var destinations: [Catalog.Destination] {
        destinationIDs.compactMap(model.catalog.destination(id:))
    }

    @ViewBuilder
    private var planning: some View {
        Section {
            ForEach(destinations) { destination in
                Text(destination.name())
            }
            .onDelete { offsets in
                let removed = offsets.map { destinationIDs[$0] }
                destinationIDs.remove(atOffsets: offsets)
                let kept = Set(destinations.flatMap { $0.sources.map(\.feedURL) })
                for id in removed {
                    for source in model.catalog.destination(id: id)?.sources ?? [] where !kept.contains(source.feedURL) {
                        chosen.remove(source.feedURL)
                    }
                }
            }
            NavigationLink {
                DestinationPicker(excluded: Set(destinationIDs)) { id in
                    destinationIDs.append(id)
                    chosen.formUnion(model.catalog.destination(id: id)?.sources.map(\.feedURL) ?? [])
                }
            } label: {
                Label(destinationIDs.isEmpty ? "Reiseziel wählen" : "Weiteres Reiseziel", systemImage: "plus")
            }
        } header: {
            Text("Reiseziele")
        } footer: {
            Text("Mehrere Ziele, etwa eine Rundreise: Zu jedem lässt sich im Briefing umschalten.")
        }

        Section {
            DatePicker("Hinreise", selection: $firstDay, displayedComponents: .date)
            DatePicker("Rückreise", selection: $lastDay, in: firstDay..., displayedComponents: .date)
        } footer: {
            Text("Ab dem Tag vor der Abreise kannst du oben im Briefing zwischen Zuhause und den Reisezielen umschalten. Die Tageslage zeigt dann auch „Vor Ort“: Überschriften übersetzt und mit Zusammenfassung.")
        }
        .onChange(of: firstDay) {
            if lastDay < firstDay { lastDay = firstDay }
        }

        ForEach(destinations) { destination in
            Section {
                ForEach(destination.sources) { source in
                    Toggle(isOn: Binding {
                        chosen.contains(source.feedURL)
                    } set: { isOn in
                        if isOn { chosen.insert(source.feedURL) } else { chosen.remove(source.feedURL) }
                    }) {
                        SourceLine(source: source)
                    }
                }
            } header: {
                Text("Quellen · \(destination.name())")
            } footer: {
                if destination.id == destinations.last?.id {
                    Text("Sie zählen nicht für deine Interessen und erscheinen nur bei den Reisezielen. Nach der Reise fragt das Briefing, ob du sie behalten möchtest.")
                }
            }
        }

        if !destinations.isEmpty {
            Section {
                Button(isEditing ? "Änderungen übernehmen" : "Urlaubsmodus einschalten") {
                    isWorking = true
                    Task {
                        await model.startTrip(to: destinations, firstDay: firstDay, lastDay: lastDay, chosen: chosen)
                        isEditing = false
                        isWorking = false
                    }
                }
                .disabled(chosen.isEmpty)
                if isEditing {
                    Button("Abbrechen", role: .cancel) { isEditing = false }
                }
            }
        }
    }
}

/// Eine Quelle des Reiseziels mit ihrer Sprache.
private struct SourceLine: View {
    let source: Catalog.CatalogSource

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source.title)
            Text(Locale.current.localizedString(forLanguageCode: source.language) ?? source.language)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Reiseziele nach Erdteil, durchsuchbar.
struct DestinationPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Schon gewählte Ziele erscheinen nicht noch einmal.
    var excluded: Set<String> = []
    let select: (String) -> Void
    @State private var query = ""

    var body: some View {
        List {
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.destinations) { destination in
                        Button {
                            select(destination.id)
                            dismiss()
                        } label: {
                            Text(destination.name())
                                .foregroundStyle(Color.primary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Reiseziel")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
    }

    private var groups: [(title: String, destinations: [Catalog.Destination])] {
        model.catalog.destinationGroups().compactMap { group in
            let matches = group.destinations.filter { destination in
                !excluded.contains(destination.id) && (query.isEmpty || destination.name().localizedStandardContains(query))
            }
            return matches.isEmpty ? nil : (group.title, matches)
        }
    }
}
