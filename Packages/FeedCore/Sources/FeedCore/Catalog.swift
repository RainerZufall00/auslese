import Foundation
import Storage

/// Der Quellen-Katalog fürs Onboarding. Liegt als `catalog.json` im App-Bundle,
/// damit später ohne Umbau eine Online-Version nachgeladen werden kann.
public struct Catalog: Codable, Sendable, Hashable {
    public var version: Int
    public var interests: [Interest]
    /// Lokale Quellen. Eine Stadt verweist über `parent` auf ihr Bundesland (bzw. Land).
    public var regions: [Region]

    public init(version: Int, interests: [Interest], regions: [Region] = []) {
        self.version = version
        self.interests = interests
        self.regions = regions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        interests = try container.decode([Interest].self, forKey: .interests)
        regions = try container.decodeIfPresent([Region].self, forKey: .regions) ?? []
    }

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
