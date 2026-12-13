import Foundation

/// Erkennt an Rubrik und Pfad, was in der Lokalpresse eines Reiseziels keine Nachricht von dort ist: Weltnachrichten,
/// Sport, Unterhaltung. Free Malaysia Today etwa führt neben Malaysia auch Agenturmeldungen über die Premier League
/// und den Krieg in der Ukraine. Messung 13.12.2026 über die Reiseziel-Feeds (`Tools/feedcheck/check-sections.py`):
/// rund 15 % der Einträge, bei Free Malaysia Today und New Straits Times fast die Hälfte.
enum LocalNews {
    /// - Parameters:
    ///   - categories: Kategorien des Eintrags, klein geschrieben.
    ///   - path: Pfad der Artikel-URL, klein geschrieben.
    static func isNotLocal(categories: Set<String>, path: String) -> Bool {
        matches(offLocalTerms, categories: categories, path: path)
    }

    /// Sport oder Unterhaltung – auch in den Quellen zu Hause keine wichtige Nachricht über ein Reiseziel.
    static func isSoft(categories: Set<String>, path: String) -> Bool {
        matches(sport.union(entertainment), categories: categories, path: path)
    }

    private static func matches(_ section: Set<String>, categories: Set<String>, path: String) -> Bool {
        // „Top World“, „Top Sports“ (Free Malaysia Today), „world-news“.
        let terms = categories.map { category in
            (category.hasPrefix("top ") ? String(category.dropFirst(4)) : category).replacingOccurrences(of: "-", with: " ")
        }
        if terms.contains(where: section.contains) { return true }
        // Nur die ersten Ebenen des Pfads: /world/…, /sports/…, /luar-negara/… – weiter hinten steht der Titel.
        return path.split(separator: "/").prefix(3).contains { segment in
            section.contains(segment.replacingOccurrences(of: "-", with: " "))
        }
    }

    static let offLocalTerms: Set<String> = world.union(sport).union(entertainment)

    static let world: Set<String> = [
        "world", "world news", "international", "international news", "foreign", "global", "middle east",
        "ausland", "welt", "mundo", "internacional", "monde", "mondo", "esteri", "wereld", "buitenland",
        "dunia", "antarabangsa", "luar negara",
    ]

    static let sport: Set<String> = [
        "sport", "sports", "sports news", "football", "soccer", "premier league", "f1", "formula 1", "tennis", "golf",
        "cricket", "rugby", "nba", "deportes", "fútbol", "futbol", "calcio", "sukan", "voetbal", "spor", "esporte",
    ]

    static let entertainment: Set<String> = [
        "entertainment", "showbiz", "celebrity", "celebrities", "hollywood", "k pop", "kpop", "gossip", "hiburan",
        "unterhaltung", "promi", "promis",
    ]
}
