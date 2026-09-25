import Foundation

/// Grobe, sprachunabhängige Schlüsselwörter: Wortanfänge (5 Zeichen) längerer Wörter.
/// Genug, um „Netanjahu“ und „Netanjahus“ zusammenzubringen, ohne Stemmer pro Sprache.
public enum Keywords {
    static let stemLength = 5

    /// Häufige Wörter, die nichts über die Geschichte verraten (als 5-Zeichen-Anfänge).
    static let stopStems: Set<String> = [
        "nicht", "werde", "wurde", "würde", "haben", "hatte", "einen", "einer", "eines", "einem", "diese", "dieser",
        "solle", "sollt", "könne", "konnt", "müsse", "heute", "neuen", "neues", "neuer", "erste", "jahre",
        "proze", "deuts", "sagte", "gegen", "unter", "zwisc", "seine", "ihren", "nachd", "warum", "wegen", "dabei",
        "sowie", "schon", "immer", "etwas", "viele", "allem", "ander", "damit", "sieht", "about", "their",
        "there", "which", "would", "after", "being", "could", "where", "these", "other", "first", "using", "while",
        "shoul", "never", "every", "still", "years", "today", "going", "thing", "right", "great",
    ]

    public static func stems(_ text: String) -> Set<String> {
        var result = Set<String>()
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where word.count >= stemLength {
            let stem = String(word.prefix(stemLength))
            if !stopStems.contains(stem) { result.insert(stem) }
        }
        return result
    }
}
