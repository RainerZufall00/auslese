import FeedCore
import Foundation
import Intelligence
import Storage
@preconcurrency import Translation

/// Urlaubsmodus: Reiseziele und Zeitraum wählen, dann lässt sich im Briefing-Tab zu jedem Ziel umschalten
/// (`BriefingPage.destination`), und die Tageslage zeigt „Vor Ort“. Die Quellen der Ziele werden dafür abonniert (Thema `Catalog.travelCategory`, zählen nicht für Profil und Hygiene); nach der Reise fragt eine Karte,
/// ob sie bleiben sollen – entfernt wird nie automatisch.
extension AppModel {
    var trip: Trip? { configuration.trip }

    /// Die Reiseziele in Reihenfolge der Reise.
    var tripDestinations: [Catalog.Destination] {
        trip?.destinations.compactMap(catalog.destination(id:)) ?? []
    }

    /// Das Reiseziel, zu dem ein Briefing-Eintrag gehört.
    /// Bei Meldungen aus den Quellen zu Hause dasselbe Ziel wie in `RefreshPipeline` (`PlaceMatcher`).
    func tripDestination(of item: BriefingItem) -> Catalog.Destination? {
        if let id = trip?.destination(of: item.source.feedURL) { return catalog.destination(id: id) }
        let homeRegion = Locale.current.region?.identifier.lowercased()
        return tripDestinations.first { destination in
            destination.id != homeRegion
                && placeMatcher(for: destination)?.matches(title: item.article.title, excerpt: item.article.excerpt) == true
        }
    }

    private func placeMatcher(for destination: Catalog.Destination) -> PlaceMatcher? {
        if let matcher = placeMatchers[destination.id] { return matcher }
        let matcher = PlaceMatcher(terms: destination.places ?? [])
        placeMatchers[destination.id] = matcher
        return matcher
    }

    /// „Malaysia und Singapur“ bzw. „Malaysia, Singapur und Thailand“.
    var tripDestinationNames: String {
        tripDestinations.map { $0.name() }.formatted(.list(type: .and))
    }

    var isTraveling: Bool {
        trip?.isActive(at: .now) ?? false
    }

    /// Die Reise ist vorbei und hat Quellen hinzugefügt: Die Karte „Zurück aus …“ fragt, was mit ihnen geschehen soll.
    var hasFinishedTrip: Bool {
        guard let trip else { return false }
        return trip.hasEnded(at: .now) && !trip.addedFeeds.isEmpty
    }

    /// Plant eine Reise (ersetzt eine geplante) und abonniert von den Quellen der Ziele die gewählten, die noch fehlen.
    func startTrip(to destinations: [Catalog.Destination], firstDay: Date, lastDay: Date, chosen: Set<URL>) async {
        let existing = Set((try? await database.sources().map(\.feedURL)) ?? [])
        var added = trip?.addedFeeds.intersection(existing) ?? []
        var feedsByDestination: [String: Set<URL>] = [:]
        var sources: [Catalog.CatalogSource] = []
        for destination in destinations {
            let picked = destination.sources.filter { chosen.contains($0.feedURL) }
            feedsByDestination[destination.id] = Set(picked.map(\.feedURL))
            sources += picked.filter { source in !sources.contains { $0.feedURL == source.feedURL } }
        }
        for catalogSource in sources where !existing.contains(catalogSource.feedURL) {
            guard var source = try? await provider.subscribe(to: catalogSource.feedURL, title: catalogSource.title, role: .interest) else { continue }
            source.category = Catalog.travelCategory
            try? await database.updateSettings(of: source)
            added.insert(catalogSource.feedURL)
        }
        // Für eine frühere Planung abonnierte Quellen, die jetzt nicht mehr gewählt sind, wieder abbestellen.
        let feeds = Set(sources.map(\.feedURL))
        await removeSources(added.subtracting(feeds))
        translatedTitles = [:]
        configuration.trip = Trip(
            destinations: destinations.map(\.id),
            firstDay: firstDay,
            lastDay: lastDay,
            feedsByDestination: feedsByDestination,
            addedFeeds: added.intersection(feeds)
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

    /// Höchstens so viele Überschriften je Seite – die Liste eines Reiseziels kann lang sein.
    static let translationLimit = 80

    /// Die nächste Sprache, deren Überschriften vom Reiseziel noch unübersetzt sind – oder `nil`.
    func nextTranslation(for articles: [Article]) -> TranslationSession.Configuration? {
        let target = FoundationModelSummarizer.Language.app.code
        guard let language = pendingTranslations(in: articles, target: target).first?.language else { return nil }
        return TranslationSession.Configuration(source: Locale.Language(identifier: language), target: Locale.Language(identifier: target))
    }

    /// Übersetzt die Überschriften einer Sprache. Fehlt das Sprachpaket, fragt das System selbst nach dem Laden;
    /// lehnt man ab oder scheitert es, bleibt diese Sprache bis zum nächsten Start im Original.
    func translateTitles(_ articles: [Article], session: TranslationSession) async {
        let target = FoundationModelSummarizer.Language.app.code
        let pending = pendingTranslations(in: articles, target: target)
        guard let language = pending.first?.language else { return }
        let batch = pending.filter { $0.language == language }
        do {
            let titles = batch.map { (id: String($0.id), text: $0.title) }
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

    private func pendingTranslations(in articles: [Article], target: String) -> [(id: Int64, title: String, language: String)] {
        let recognizer = TextLanguage()
        return articles.prefix(Self.translationLimit).compactMap { article in
            guard let id = article.id, translatedTitles[id] == nil else { return nil }
            let text = [article.title, article.excerpt ?? ""].joined(separator: " ")
            guard let language = recognizer.code(of: text),
                  !language.hasPrefix(target),
                  !failedTranslationLanguages.contains(language) else { return nil }
            return (id, article.title, language)
        }
    }
}

extension AppModel {
    /// Kurz für die Einstellungen: Reiseziele oder „Aus“.
    var tripLabel: String {
        trip == nil ? String(localized: "Aus") : tripDestinationNames
    }
}
