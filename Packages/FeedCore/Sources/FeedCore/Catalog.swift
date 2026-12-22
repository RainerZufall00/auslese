import Foundation
import Storage

/// Der Quellen-Katalog fürs Onboarding. Liegt als `catalog.json` im App-Bundle,
/// damit später ohne Umbau eine Online-Version nachgeladen werden kann.
public struct Catalog: Codable, Sendable, Hashable {
    public var version: Int
    public var interests: [Interest]
    /// Lokale Quellen. Eine Stadt verweist über `parent` auf ihr Bundesland (bzw. Land).
    public var regions: [Region]
    /// Reiseziele für den Urlaubsmodus.
    public var destinations: [Destination]

    public init(version: Int, interests: [Interest], regions: [Region] = [], destinations: [Destination] = []) {
        self.version = version
        self.interests = interests
        self.regions = regions
        self.destinations = destinations
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        interests = try container.decode([Interest].self, forKey: .interests)
        regions = try container.decodeIfPresent([Region].self, forKey: .regions) ?? []
        destinations = try container.decodeIfPresent([Destination].self, forKey: .destinations) ?? []
    }

    /// Ein Reiseziel: Quellen auf Deutsch bzw. Englisch vor Ort, ein bis zwei Leitmedien in Landessprache und die
    /// Reisehinweise von GOV.UK als Feed. Neue Feeds vorher mit `Tools/feedcheck` prüfen.
    public struct Destination: Codable, Sendable, Hashable, Identifiable {
        /// Ländercode nach ISO 3166-1, klein geschrieben (`xk` für Kosovo). Den Namen liefert `Locale`.
        public var id: String
        /// Erdteil bzw. Gegend („Europa“, „Naher Osten“ …), übersetzt über die Tabelle `Catalog`.
        public var group: String
        /// Kennung der Reise- und Sicherheitshinweise des Auswärtigen Amts.
        public var advisory: String?
        /// Namen des Landes, Bewohner, Städte und Gegenden auf Deutsch und Englisch, klein geschrieben; `*` am Ende
        /// heißt „Wortanfang“ (`malaysi*` für Malaysias, malaysisch, Malaysian). Damit findet `PlaceMatcher` Meldungen
        /// über das Reiseziel in den Quellen zu Hause.
        public var places: [String]?
        public var sources: [CatalogSource]

        public init(id: String, group: String, advisory: String? = nil, places: [String]? = nil, sources: [CatalogSource]) {
            self.id = id
            self.group = group
            self.advisory = advisory
            self.places = places
            self.sources = sources
        }

        public func name(in locale: Locale = .current) -> String {
            locale.localizedString(forRegionCode: id.uppercased()) ?? id.uppercased()
        }

        /// Die Reise- und Sicherheitshinweise des Auswärtigen Amts (leitet auf die Seite des Landes weiter).
        public var advisoryURL: URL? {
            advisory.flatMap { URL(string: "https://www.auswaertiges-amt.de/de/service/laender/-/\($0)") }
        }
    }

    /// Reiseziele gruppiert nach Erdteil, in Katalogreihenfolge, innerhalb einer Gruppe nach Namen.
    public func destinationGroups(locale: Locale = .current) -> [(title: String, destinations: [Destination])] {
        var result: [(title: String, destinations: [Destination])] = []
        for destination in destinations {
            if let index = result.firstIndex(where: { $0.title == destination.group }) {
                result[index].destinations.append(destination)
            } else {
                result.append((destination.group, [destination]))
            }
        }
        return result.map { group in
            (group.title, group.destinations.sorted { $0.name(in: locale).localizedStandardCompare($1.name(in: locale)) == .orderedAscending })
        }
    }

    public func destination(id: String) -> Destination? {
        destinations.first { $0.id == id }
    }

    /// Thema für Quellen, die für eine Reise abonniert wurden – sie zählen nicht für Profil und Hygiene.
    public static let travelCategory = "travel"

    /// Katalog-Feeds, die auf eine andere Adresse umgezogen sind – bestehende Abos ziehen beim Aktualisieren mit
    /// (`AppModel.moveRenamedFeeds`). Hier: von der Zeitleiste auf den von der Redaktion sortierten Feed, damit
    /// „Das Wichtigste“ sieht, was sie oben führt.
    public static let movedFeeds: [URL: URL] = [
        URL(string: "https://www.spiegel.de/schlagzeilen/index.rss")!: URL(string: "https://www.spiegel.de/index.rss")!,
        URL(string: "https://www.nzz.ch/recent.rss")!: URL(string: "https://www.nzz.ch/startseite.rss")!,
        URL(string: "https://www.handelsblatt.com/contentexport/feed/schlagzeilen")!:
            URL(string: "https://www.handelsblatt.com/contentexport/feed/top-themen")!,
        // iOS blockiert http, die alte Adresse hat nie geladen.
        URL(string: "http://feeds2.feedburner.com/itsnicethat/SlXC")!: URL(string: "https://feeds2.feedburner.com/itsnicethat/SlXC")!,
    ]

    public struct Region: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        public var parent: String?
        public var sources: [CatalogSource]
    }

    public struct Interest: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        /// Oberbegriff, unter dem die Kachel im Onboarding steht („Technik“, „Wissen“ …).
        public var group: String?
        /// SF-Symbol für die Kachel.
        public var symbol: String?
        /// Beschreibender Text – sein Embedding ist der Kaltstart fürs Interessenprofil.
        public var keywords: String?
        public var sources: [CatalogSource]

        /// Text, aus dem das Embedding dieses Interesses entsteht.
        public var seedText: String {
            keywords ?? title
        }
    }

    public struct CatalogSource: Codable, Sendable, Hashable, Identifiable {
        public var title: String
        public var feedURL: URL
        public var siteURL: URL?
        public var language: String
        public var role: SourceRole

        public var id: URL { feedURL }
    }

    public static let empty = Catalog(version: 0, interests: [])

    public static func load(from url: URL) throws -> Catalog {
        try decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: data)
    }

    /// Für die Sprache der App: Titel übersetzt, und je Thema stehen Quellen in dieser Sprache vorn –
    /// im Onboarding sind die ersten vorausgewählt. Ebenso stehen Länder vorn, deren Quellen (samt Unterregionen)
    /// mindestens zur Hälfte in dieser Sprache sind. Sonst bleibt die Reihenfolge erhalten.
    public func localized(language: String, translate: (String) -> String) -> Catalog {
        var catalog = self
        catalog.interests = interests.map { interest in
            var interest = interest
            interest.title = translate(interest.title)
            interest.group = interest.group.map(translate)
            let preferred = interest.sources.filter { $0.language == language }
            interest.sources = preferred + interest.sources.filter { $0.language != language }
            return interest
        }
        let roots = regions.map(rootID(of:))
        var counts: [String: (matching: Int, total: Int)] = [:]
        for (region, root) in zip(regions, roots) {
            counts[root, default: (0, 0)].matching += region.sources.count { $0.language == language }
            counts[root, default: (0, 0)].total += region.sources.count
        }
        let isPreferred = roots.map { root in
            counts[root].map { $0.total > 0 && 2 * $0.matching >= $0.total } ?? false
        }
        let sorted = zip(regions, isPreferred).filter { $1 }.map(\.0) + zip(regions, isPreferred).filter { !$1 }.map(\.0)
        catalog.regions = sorted.map { region in
            var region = region
            region.title = translate(region.title)
            return region
        }
        catalog.destinations = destinations.map { destination in
            var destination = destination
            destination.group = translate(destination.group)
            return destination
        }
        return catalog
    }

    /// Kennung der obersten Region, zu der `region` gehört.
    private func rootID(of region: Region) -> String {
        var visited: Set<String> = [region.id]
        var current = region
        while let parent = current.parent.flatMap({ id in regions.first { $0.id == id } }),
              visited.insert(parent.id).inserted {
            current = parent
        }
        return current.id
    }

    /// Regionen ohne übergeordnete Region (Bundesländer, Länder, Stadtstaaten).
    public var topLevelRegions: [Region] {
        regions.filter { $0.parent == nil }
    }

    public func subregions(of region: Region) -> [Region] {
        regions.filter { $0.parent == region.id }
    }

    /// Quellen einer Region samt der übergeordneten Regionen – die Stadt zuerst, dann das Land.
    public func sources(forRegion regionID: String) -> [CatalogSource] {
        var seen: Set<URL> = []
        var visited: Set<String> = []
        var result: [CatalogSource] = []
        var current = regions.first { $0.id == regionID }
        while let region = current, visited.insert(region.id).inserted {
            result += region.sources.filter { seen.insert($0.feedURL).inserted }
            current = region.parent.flatMap { parent in regions.first { $0.id == parent } }
        }
        return result
    }

    /// Thema für Quellen aus dem Regionalteil.
    public static let regionalCategory = "regional"

    /// Das Thema einer Quelle: die erste Kategorie, in der ihr Feed vorkommt, sonst `regional`, sonst `nil`.
    public func category(forFeedURL url: URL) -> String? {
        if let interest = interests.first(where: { $0.sources.contains { $0.feedURL == url } }) {
            return interest.id
        }
        if regions.contains(where: { $0.sources.contains { $0.feedURL == url } }) {
            return Self.regionalCategory
        }
        return nil
    }

    /// Kategorien gruppiert nach Oberbegriff, in Katalogreihenfolge.
    public var interestGroups: [(title: String, interests: [Interest])] {
        var result: [(title: String, interests: [Interest])] = []
        for interest in interests {
            let title = interest.group ?? ""
            if let index = result.firstIndex(where: { $0.title == title }) {
                result[index].interests.append(interest)
            } else {
                result.append((title, [interest]))
            }
        }
        return result
    }

    /// Quellen der gewählten Interessen, ohne Duplikate, in Katalogreihenfolge.
    public func sources(for interestIDs: Set<String>) -> [CatalogSource] {
        var seen: Set<URL> = []
        return interests
            .filter { interestIDs.contains($0.id) }
            .flatMap(\.sources)
            .filter { seen.insert($0.feedURL).inserted }
    }
}
