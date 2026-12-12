import Foundation

/// Urlaubsmodus: eine Reise mit einem oder mehreren Zielen und einem Zeitraum. Während der Reise lässt sich im Briefing
/// zu jedem Ziel umschalten, „Vor Ort“ steht in der Tageslage; danach fragt eine Karte, ob die neu abonnierten Quellen
/// bleiben sollen – entfernt wird nie automatisch.
public struct Trip: Sendable, Hashable {
    /// Ländercodes der Reiseziele aus dem Katalog (`Catalog.Destination.id`, ISO 3166 klein geschrieben), in
    /// Reihenfolge der Reise.
    public var destinations: [String]
    /// Erster Reisetag, 0 Uhr.
    public var start: Date
    /// Ende des letzten Reisetags.
    public var end: Date
    /// Je Reiseziel die Quellen, deren Artikel dort unter „Vor Ort“ stehen – auch vorher schon abonnierte.
    public var feedsByDestination: [String: Set<URL>]
    /// Für die Reise neu abonniert: Nur diese bietet die Karte nach der Reise zum Entfernen an.
    public var addedFeeds: Set<URL>

    public init(destinations: [String], start: Date, end: Date, feedsByDestination: [String: Set<URL>], addedFeeds: Set<URL>) {
        self.destinations = destinations
        self.start = start
        self.end = end
        self.feedsByDestination = feedsByDestination
        self.addedFeeds = addedFeeds
    }

    /// Erster und letzter Reisetag als ganze Tage im Kalender des Geräts.
    public init(
        destinations: [String],
        firstDay: Date,
        lastDay: Date,
        feedsByDestination: [String: Set<URL>],
        addedFeeds: Set<URL>,
        calendar: Calendar = .current
    ) {
        let start = calendar.startOfDay(for: min(firstDay, lastDay))
        let lastStart = calendar.startOfDay(for: max(firstDay, lastDay))
        let end = calendar.date(byAdding: .day, value: 1, to: lastStart) ?? lastStart.addingTimeInterval(86400)
        self.init(destinations: destinations, start: start, end: end, feedsByDestination: feedsByDestination, addedFeeds: addedFeeds)
    }

    /// Alle Quellen aller Reiseziele.
    public var feeds: Set<URL> {
        feedsByDestination.values.reduce(into: []) { $0.formUnion($1) }
    }

    /// Zu welchem Reiseziel eine Quelle gehört – bei mehreren zum ersten in Reihenfolge der Reise.
    public func destination(of feed: URL) -> String? {
        destinations.first { feedsByDestination[$0]?.contains(feed) ?? false }
    }

    /// Schon am Tag vor der Abreise, damit man vorher weiß, was dort los ist.
    public static let lead: TimeInterval = 86400

    public func isActive(at now: Date) -> Bool {
        start.addingTimeInterval(-Self.lead) <= now && now < end
    }

    public func hasEnded(at now: Date) -> Bool {
        now >= end
    }

    /// Letzter Reisetag (für die Anzeige).
    public var lastDay: Date {
        end.addingTimeInterval(-1)
    }
}

extension Trip: Codable {
    private enum CodingKeys: String, CodingKey {
        case destinations, start, end, feedsByDestination, addedFeeds
        /// Bis Build 2612121735 gab es nur ein Reiseziel.
        case destination, feeds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = try container.decode(Date.self, forKey: .start)
        end = try container.decode(Date.self, forKey: .end)
        addedFeeds = try container.decodeIfPresent(Set<URL>.self, forKey: .addedFeeds) ?? []
        if let destinations = try container.decodeIfPresent([String].self, forKey: .destinations) {
            self.destinations = destinations
            feedsByDestination = try container.decodeIfPresent([String: Set<URL>].self, forKey: .feedsByDestination) ?? [:]
        } else {
            let destination = try container.decode(String.self, forKey: .destination)
            destinations = [destination]
            feedsByDestination = [destination: try container.decodeIfPresent(Set<URL>.self, forKey: .feeds) ?? []]
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(destinations, forKey: .destinations)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(feedsByDestination, forKey: .feedsByDestination)
        try container.encode(addedFeeds, forKey: .addedFeeds)
    }
}
