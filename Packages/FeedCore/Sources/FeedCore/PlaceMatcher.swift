import Foundation

/// Findet Meldungen über ein Reiseziel in den Quellen zu Hause: Ein Waldbrand in Malaysia steht bei der tagesschau nur
/// klein, ist vor Ort aber wichtig. Gesucht wird in der Überschrift und im ersten Satz des Anrisses nach den Begriffen
/// aus `Catalog.Destination.places` – ganze Wörter, mit `*` als Wortanfang.
public struct PlaceMatcher {
    private let expression: NSRegularExpression

    public init?(terms: [String]) {
        let alternatives = terms.compactMap { term -> String? in
            let isPrefix = term.hasSuffix("*")
            let word = isPrefix ? String(term.dropLast()) : term
            guard !word.isEmpty else { return nil }
            return NSRegularExpression.escapedPattern(for: word) + (isPrefix ? "" : #"(?![\p{L}\p{N}])"#)
        }
        guard !alternatives.isEmpty,
              let expression = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])(?:"# + alternatives.joined(separator: "|") + ")",
                                                        options: [.caseInsensitive])
        else { return nil }
        self.expression = expression
    }

    public func matches(title: String, excerpt: String?) -> Bool {
        let text = title + " " + Self.lead(of: excerpt ?? "")
        return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Der erste Satz – weiter hinten wird ein Land oft nur nebenbei erwähnt („… Stationen sind Japan und Malaysia“).
    static func lead(of excerpt: String) -> String {
        let head = excerpt.prefix(240)
        guard let end = head.firstRange(of: ". ") else { return String(head) }
        return String(head[..<end.lowerBound])
    }
}
