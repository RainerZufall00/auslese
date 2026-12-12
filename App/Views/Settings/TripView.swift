import FeedCore
import Intelligence
import Storage
import SwiftUI

/// Urlaubsmodus: Reiseziel und Zeitraum wählen. Während der Reise (ab dem Tag vor der Abreise) steht im Briefing
/// „Vor Ort“ mit Nachrichten vom Reiseziel – Überschriften übersetzt, Zusammenfassungen in der Sprache der App.
struct TripView: View {
    @Environment(AppModel.self) private var model
    @State private var destinationID: String?
    @State private var firstDay = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @State private var lastDay = Calendar.current.date(byAdding: .day, value: 8, to: .now) ?? .now
    @State private var chosen: Set<URL> = []
    @State private var isWorking = false
    @State private var isConfirmingEnd = false

    var body: some View {
        Form {
            if let trip = model.trip, let destination = model.tripDestination {
                current(trip, destination: destination)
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
    private func current(_ trip: Trip, destination: Catalog.Destination) -> some View {
        Section {
            LabeledContent("Reiseziel", value: destination.name())
            DatePicker("Hinreise", selection: dayBinding(\.start), displayedComponents: .date)
            DatePicker("Rückreise", selection: dayBinding(\.lastDay), in: trip.start..., displayedComponents: .date)
        } footer: {
            Text(status(of: trip))
        }

        Section {
            ForEach(destination.sources.filter { trip.feeds.contains($0.feedURL) }) { source in
                SourceLine(source: source)
            }
        } header: {
            Text("Quellen vor Ort")
        }

        if let url = destination.advisoryURL {
            Section {
                Link(destination: url) {
                    Label("Reise- und Sicherheitshinweise", systemImage: "exclamationmark.shield")
                }
            } footer: {
                Text("Vom Auswärtigen Amt, öffnet die Website.")
            }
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
            return String(localized: "„Vor Ort“ steht jetzt oben im Briefing.")
        }
        return String(localized: "„Vor Ort“ erscheint am Tag vor der Abreise im Briefing.")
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
                destination: trip.destination,
                firstDay: first,
                lastDay: last,
                feeds: trip.feeds,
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

    // MARK: Neue Reise

    private var destination: Catalog.Destination? {
        destinationID.flatMap(model.catalog.destination(id:))
    }

    @ViewBuilder
    private var planning: some View {
        Section {
            NavigationLink {
                DestinationPicker(selection: $destinationID)
            } label: {
                LabeledContent("Reiseziel", value: destination?.name() ?? String(localized: "Auswählen"))
            }
            DatePicker("Hinreise", selection: $firstDay, displayedComponents: .date)
            DatePicker("Rückreise", selection: $lastDay, in: firstDay..., displayedComponents: .date)
        } footer: {
            Text("Ab dem Tag vor der Abreise steht im Briefing „Vor Ort“: was am Reiseziel wichtig ist, Überschriften übersetzt und mit Zusammenfassung.")
        }
        .onChange(of: destinationID) {
            chosen = Set(destination?.sources.map(\.feedURL) ?? [])
        }
        .onChange(of: firstDay) {
            if lastDay < firstDay { lastDay = firstDay }
        }

        if let destination {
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
                Text("Quellen vor Ort")
            } footer: {
                Text("Sie zählen nicht für deine Interessen und erscheinen nur unter „Vor Ort“. Nach der Reise fragt das Briefing, ob du sie behalten möchtest.")
            }

            Section {
                Button("Urlaubsmodus einschalten") {
                    isWorking = true
                    let sources = destination.sources.filter { chosen.contains($0.feedURL) }
                    Task {
                        await model.startTrip(to: destination, firstDay: firstDay, lastDay: lastDay, sources: sources)
                        isWorking = false
                    }
                }
                .disabled(chosen.isEmpty)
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
    @Binding var selection: String?
    @State private var query = ""

    var body: some View {
        List {
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.destinations) { destination in
                        Button {
                            selection = destination.id
                            dismiss()
                        } label: {
                            HStack {
                                Text(destination.name())
                                    .foregroundStyle(Color.primary)
                                Spacer()
                                if selection == destination.id {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Reiseziel")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
    }

    private var groups: [(title: String, destinations: [Catalog.Destination])] {
        let all = model.catalog.destinationGroups()
        guard !query.isEmpty else { return all }
        return all.compactMap { group in
            let matches = group.destinations.filter { $0.name().localizedStandardContains(query) }
            return matches.isEmpty ? nil : (group.title, matches)
        }
    }
}
