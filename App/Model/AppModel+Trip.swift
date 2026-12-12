import FeedCore
import Foundation
import Intelligence
import Storage
@preconcurrency import Translation

/// Urlaubsmodus: Reiseziel und Zeitraum wählen, dann steht „Vor Ort“ im Briefing. Die Quellen des Ziels werden dafür
/// abonniert (Thema `Catalog.travelCategory`, zählen nicht für Profil und Hygiene); nach der Reise fragt eine Karte,
/// ob sie bleiben sollen – entfernt wird nie automatisch.
extension AppModel {
    var trip: Trip? { configuration.trip }

    var tripDestination: Catalog.Destination? {
        trip.flatMap { catalog.destination(id: $0.destination) }
    }

    var isTraveling: Bool {
        trip?.isActive(at: .now) ?? false
    }

    /// Die Reise ist vorbei und hat Quellen hinzugefügt: Die Karte „Zurück aus …“ fragt, was mit ihnen geschehen soll.
    var hasFinishedTrip: Bool {
        guard let trip else { return false }
        return trip.hasEnded(at: .now) && !trip.addedFeeds.isEmpty
    }

    /// Plant eine Reise (ersetzt eine geplante) und abonniert die gewählten Quellen, die noch fehlen.
    func startTrip(to destination: Catalog.Destination, firstDay: Date, lastDay: Date, sources: [Catalog.CatalogSource]) async {
        let existing = Set((try? await database.sources().map(\.feedURL)) ?? [])
        var added = trip?.addedFeeds.intersection(existing) ?? []
        for catalogSource in sources where !existing.contains(catalogSource.feedURL) {
            guard var source = try? await provider.subscribe(to: catalogSource.feedURL, title: catalogSource.title, role: .interest) else { continue }
            source.category = Catalog.travelCategory
            try? await database.updateSettings(of: source)
            added.insert(catalogSource.feedURL)
        }
        // Für eine frühere Planung abonnierte Quellen, die jetzt nicht mehr gewählt sind, wieder abbestellen.
        let chosen = Set(sources.map(\.feedURL))
        await removeSources(added.subtracting(chosen))
        translatedTitles = [:]
        configuration.trip = Trip(
            destination: destination.id,
            firstDay: firstDay,
            lastDay: lastDay,
            feeds: chosen,
            addedFeeds: added.intersection(chosen)
        )
        await refresh()
    }

    /// Beendet bzw. verwirft die Reise. Die für sie abonnierten Quellen werden entfernt oder zu normalen Quellen.
    func finishTrip(removingSources: Bool) async {
        guard let trip else { return }
        if removingSources {
            await removeSources(trip.addedFeeds)
        } else {
            for var source in (try? await database.sources()) ?? [] where trip.addedFeeds.contains(source.feedURL) {
                source.category = catalog.category(forFeedURL: source.feedURL)
                try? await database.updateSettings(of: source)
            }
        }
        translatedTitles = [:]
        configuration.trip = nil
    }

    /// Eine Reise ohne eigene Quellen endet still – es gibt nichts zu fragen.
    func endFinishedTripIfQuiet() {
        if let trip, trip.hasEnded(at: .now), trip.addedFeeds.isEmpty {
            configuration.trip = nil
        }
    }

    private func removeSources(_ feeds: Set<URL>) async {
        guard !feeds.isEmpty else { return }
        for source in (try? await database.sources()) ?? [] where feeds.contains(source.feedURL) {
            try? await provider.unsubscribe(source)
        }
    }

    // MARK: Überschriften übersetzen

    /// Die nächste Sprache, deren Überschriften unter „Vor Ort“ noch unübersetzt sind – oder `nil`.
    func nextTranslation(for items: [BriefingItem]) -> TranslationSession.Configuration? {
        let target = FoundationModelSummarizer.Language.app.code
        guard let language = pendingTranslations(in: items, target: target).first?.language else { return nil }
        return TranslationSession.Configuration(source: Locale.Language(identifier: language), target: Locale.Language(identifier: target))
    }

    /// Übersetzt die Überschriften einer Sprache. Fehlt das Sprachpaket, fragt das System selbst nach dem Laden;
    /// lehnt man ab oder scheitert es, bleibt diese Sprache bis zum nächsten Start im Original.
    func translateTitles(_ items: [BriefingItem], session: TranslationSession) async {
        let target = FoundationModelSummarizer.Language.app.code
        guard let language = pendingTranslations(in: items, target: target).first?.language else { return }
        let batch = pendingTranslations(in: items, target: target).filter { $0.language == language }
        do {
            let titles = batch.map { (id: String($0.item.id), text: $0.item.article.title) }
            for (id, text) in try await Self.translate(titles, session: session) {
                if let id = Int64(id) { translatedTitles[id] = text }
            }
        } catch {
            failedTranslationLanguages.insert(language)
        }
    }

    /// Außerhalb des Main Actors: Die Anfragen entstehen dort, wo die Sitzung sie auch verarbeitet.
    nonisolated private static func translate(_ titles: [(id: String, text: String)], session: TranslationSession) async throws -> [(id: String, text: String)] {
        let requests = titles.map { TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id) }
        return try await session.translations(from: requests).compactMap { response in
            response.clientIdentifier.map { (id: $0, text: response.targetText) }
        }
    }

    private func pendingTranslations(in items: [BriefingItem], target: String) -> [(item: BriefingItem, language: String)] {
        let recognizer = TextLanguage()
        return items.compactMap { item in
            guard translatedTitles[item.id] == nil else { return nil }
            let text = [item.article.title, item.article.excerpt ?? ""].joined(separator: " ")
            guard let language = recognizer.code(of: text),
                  !language.hasPrefix(target),
                  !failedTranslationLanguages.contains(language) else { return nil }
            return (item, language)
        }
    }
}

extension AppModel {
    /// Kurz für die Einstellungen: Reiseziel oder „Aus“.
    var tripLabel: String {
        tripDestination.map { $0.name() } ?? String(localized: "Aus")
    }
}
