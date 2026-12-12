import CloudBackup
import FeedCore
import Intelligence
import Foundation
import Storage

/// Quellen: Themen, Abonnieren, OPML und die Vorschläge der Quellen-Hygiene.
extension AppModel {
    /// Gibt Quellen ohne Thema das Thema aus dem Katalog (auch bestehenden Abos nach einem Update).
    func assignCategories() async {
        let catalog = catalog
        try? await database.assignMissingCategories { catalog.category(forFeedURL: $0) }
    }

    /// Zieht Abos umgezogener Katalog-Feeds mit (`Catalog.movedFeeds`), auch nach einem älteren Backup;
    /// gewählte Hauptquellen folgen. Läuft bei jedem Aktualisieren und tut meist nichts.
    func moveRenamedFeeds() async {
        guard let moved = try? await database.moveFeeds(Catalog.movedFeeds), !moved.isEmpty,
              let feeds = configuration.mainSourceFeeds else { return }
        let updated = Set(feeds.map { moved[$0] ?? $0 })
        if updated != feeds { configuration.mainSourceFeeds = updated }
    }

    /// Pseudo-Thema für Quellen ohne Katalog-Thema (z. B. per URL hinzugefügt).
    static let uncategorized = "_ohneThema"

    /// Titel eines Themas für die Oberfläche.
    func categoryTitle(_ id: String) -> String {
        if id == Self.uncategorized { return String(localized: "Weitere Quellen") }
        if id == Catalog.travelCategory {
            return trip == nil ? String(localized: "Reise") : String(localized: "Reise: \(tripDestinationNames)")
        }
        if id == Catalog.regionalCategory {
            return selectedRegion.flatMap { region in catalog.regions.first { $0.id == region }?.title } ?? String(localized: "Lokales")
        }
        return catalog.interests.first { $0.id == id }?.title ?? id
    }

    /// Die Themen der abonnierten Quellen: Lokales zuerst, dann in Katalogreihenfolge.
    func orderedCategories(of sources: [Source]) -> [String] {
        let used = Set(sources.compactMap(\.category))
        let order = [Catalog.regionalCategory] + catalog.interests.map(\.id)
        return order.filter(used.contains) + used.subtracting(order).sorted()
    }

    /// Die Themen zum Durchblättern im Briefing – wie `orderedCategories`, dazu am Ende die Quellen ohne Thema.
    func browsableTopics(of sources: [Source]) -> [String] {
        // Während der Reise stehen die Reiseziele einzeln unter „Vor Ort“ in der Themenleiste.
        let topics = orderedCategories(of: sources).filter { !(isTraveling && $0 == Catalog.travelCategory) }
        return topics + (sources.contains { $0.category == nil } ? [Self.uncategorized] : [])
    }

    func categorySymbol(_ id: String) -> String {
        if id == Self.uncategorized { return "ellipsis.circle" }
        if id == Catalog.regionalCategory { return "mappin.and.ellipse" }
        if id == Catalog.travelCategory { return "airplane" }
        return catalog.interests.first { $0.id == id }?.symbol ?? "square.grid.2x2"
    }

    /// - Parameters:
    ///   - iCloud: Backup und Abgleich zwischen Geräten gleich einschalten.
    ///   - backup: Zusätzlich zur Auswahl übernehmen, etwa vom iPad. Scheitert das, bleibt das Onboarding offen.
    func completeOnboarding(
        interests: Set<String>,
        region: String?,
        sources: [Catalog.CatalogSource],
        iCloud: Bool = false,
        restoring backup: StoredBackup? = nil
    ) async throws {
        for source in sources {
            _ = try? await provider.subscribe(to: source.feedURL, title: source.title, role: source.role)
        }
        selectedInterests = interests.sorted()
        defaults.set(selectedInterests, forKey: Keys.interests)
        selectedRegion = region
        defaults.set(region, forKey: Keys.region)
        if let backup {
            try await applyBackup(backup)
        }
        hasCompletedOnboarding = true
        if iCloud {
            isSyncEnabled = true
        }
        if iCloud, !isBackupEnabled {
            isBackupEnabled = true // sichert sofort
        } else {
            scheduleBackup()
        }
        await refresh()
    }

    /// - Parameter category: Thema; `nil` übernimmt es aus dem Katalog, falls die Quelle dort steht.
    func subscribe(to feedURL: URL, title: String?, role: SourceRole, category: String? = nil) async throws {
        var source = try await provider.subscribe(to: feedURL, title: title, role: role)
        if let category {
            source.category = category
            try await database.updateSettings(of: source)
        }
        scheduleBackup()
        await refresh()
    }

    func unsubscribe(_ source: Source) async {
        try? await provider.unsubscribe(source)
        scheduleBackup()
        await rebuildBriefing()
    }

    func update(_ source: Source) async {
        guard let id = source.id else { return }
        let previous = try? await database.source(id: id)
        try? await database.updateSettings(of: source)
        if previous?.effectiveVelocity != source.effectiveVelocity {
            try? await pipeline.recomputeExpiry(for: source)
        }
        scheduleBackup()
        await rebuildBriefing()
    }

    /// - Returns: Anzahl neu abonnierter Quellen.
    func importOPML(_ data: Data) async throws -> Int {
        let outlines = try OPML.parse(data)
        let existing = Set(try await database.sources().map(\.feedURL))
        let new = outlines.filter { !existing.contains($0.feedURL) }
        for outline in new {
            _ = try await provider.subscribe(to: outline.feedURL, title: outline.title, role: .interest)
        }
        if !new.isEmpty {
            scheduleBackup()
            await refresh()
        }
        return new.count
    }

    func exportOPML() async throws -> String {
        let outlines = try await database.sources().map {
            OPMLOutline(title: $0.title, feedURL: $0.feedURL, siteURL: $0.siteURL)
        }
        return OPML.export(outlines)
    }

    // MARK: Hygiene

    func resolve(_ item: HygieneSuggestionItem, accept: Bool) async {
        if accept {
            switch item.hygieneSuggestion.kind {
            case .unfollow, .remove, .reviewOverview:
                await unsubscribe(item.source)
            case .highlightsOnly:
                var source = item.source
                source.mode = .highlights
                await update(source)
            }
        }
        // Beim Entfolgen verschwindet der Vorschlag mit der Quelle; sonst als erledigt markieren.
        try? await database.resolveHygieneSuggestion(id: item.id, as: accept ? .accepted : .dismissed)
    }
}
