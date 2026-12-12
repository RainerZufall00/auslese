import Foundation

/// Urlaubsmodus: eine Reise mit Ziel und Zeitraum. Während der Reise zeigt das Briefing „Vor Ort“ mit den Quellen des
/// Reiseziels; danach fragt eine Karte, ob die neu abonnierten Quellen bleiben sollen – entfernt wird nie automatisch.
public struct Trip: Sendable, Hashable, Codable {
    /// Ländercode des Reiseziels aus dem Katalog (`Catalog.Destination.id`, ISO 3166 klein geschrieben).
    public var destination: String
    /// Erster Reisetag, 0 Uhr.
    public var start: Date
    /// Ende des letzten Reisetags.
    public var end: Date
    /// Alle Quellen des Reiseziels, deren Artikel unter „Vor Ort“ stehen – auch vorher schon abonnierte.
    public var feeds: Set<URL>
    /// Davon für die Reise neu abonniert: Nur diese bietet die Karte nach der Reise zum Entfernen an.
    public var addedFeeds: Set<URL>

    public init(destination: String, start: Date, end: Date, feeds: Set<URL>, addedFeeds: Set<URL>) {
        self.destination = destination
        self.start = start
        self.end = end
        self.feeds = feeds
        self.addedFeeds = addedFeeds
    }

    /// Schon am Tag vor der Abreise, damit man vorher weiß, was dort los ist.
    public static let lead: TimeInterval = 86400

    public func isActive(at now: Date) -> Bool {
        start.addingTimeInterval(-Self.lead) <= now && now < end
    }

    public func hasEnded(at now: Date) -> Bool {
        now >= end
    }

    /// Erster und letzter Reisetag als ganze Tage im Kalender des Geräts.
    public init(destination: String, firstDay: Date, lastDay: Date, feeds: Set<URL>, addedFeeds: Set<URL>, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: min(firstDay, lastDay))
        let lastStart = calendar.startOfDay(for: max(firstDay, lastDay))
        let end = calendar.date(byAdding: .day, value: 1, to: lastStart) ?? lastStart.addingTimeInterval(86400)
        self.init(destination: destination, start: start, end: end, feeds: feeds, addedFeeds: addedFeeds)
    }

    /// Letzter Reisetag (für die Anzeige).
    public var lastDay: Date {
        end.addingTimeInterval(-1)
    }
}
