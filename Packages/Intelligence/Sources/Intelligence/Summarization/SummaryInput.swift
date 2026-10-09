import Foundation

/// Der Text, den das Sprachmodell zusammenfasst – aufbereitet und aufs Kontextfenster gekürzt.
///
/// Das On-Device-Modell verarbeitet höchstens 4.096 Tokens für Anweisungen, Artikel und Antwort zusammen.
/// Gekürzt wird nach Absätzen vom Ende her: Bei Nachrichten steht das Wichtigste oben.
public struct SummaryInput: Sendable, Hashable {
    public var title: String
    public var paragraphs: [String]

    /// Darunter lohnt keine Zusammenfassung – das wäre nur der Teaser in anderen Worten.
    public static let minimumWords = 120
    /// Kürzere Absätze sind meist Navigation, Bildnachweise oder Zeitstempel.
    static let minimumParagraphWords = 5
    /// Grob 2.000–2.500 Tokens deutscher Text; lässt Platz für Anweisungen und Antwort.
    public static let characterBudget = 7_000

    public init(title: String, paragraphs: [String]) {
        self.title = title
        self.paragraphs = paragraphs
    }

    /// Bereitet Titel und Absätze auf; `nil`, wenn der Text zu kurz ist.
    public static func make(title: String, paragraphs: [String], characterBudget: Int = characterBudget) -> SummaryInput? {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Brotkrumen („Startseite“, „Verbraucher“), „Stand: …“-Zeilen und der wiederholte Titel lenken das Modell nur ab.
        let cleaned = paragraphs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.split(whereSeparator: \.isWhitespace).count >= minimumParagraphWords }
            .filter { $0.lowercased() != normalizedTitle }
        let words = cleaned.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
        guard words >= minimumWords else { return nil }
        return SummaryInput(title: title.trimmingCharacters(in: .whitespacesAndNewlines), paragraphs: cleaned)
            .truncated(toCharacters: characterBudget)
    }

    public var characterCount: Int {
        paragraphs.reduce(0) { $0 + $1.count }
    }

    public var wordCount: Int {
        paragraphs.reduce(0) { $0 + $1.split(whereSeparator: \.isWhitespace).count }
    }

    /// Ganze Absätze, solange sie ins Budget passen; ein zu langer erster Absatz wird am Satzende gekürzt.
    public func truncated(toCharacters budget: Int) -> SummaryInput {
        var kept: [String] = []
        var used = 0
        for paragraph in paragraphs {
            if used + paragraph.count <= budget {
                kept.append(paragraph)
                used += paragraph.count + 2
            } else {
                if kept.isEmpty { kept.append(Self.cut(paragraph, to: budget)) }
                break
            }
        }
        return SummaryInput(title: title, paragraphs: kept)
    }

    /// Der Prompt für das Modell.
    public var prompt: String {
        prompt(for: .german)
    }

    /// Beschriftet in der Sprache der Zusammenfassung – das hilft dem Modell, bei ihr zu bleiben.
    public func prompt(for language: FoundationModelSummarizer.Language) -> String {
        let body = paragraphs.joined(separator: "\n\n")
        return switch language {
        case .german: "Titel: \(title)\n\nArtikel:\n\(body)"
        case .english: "Title: \(title)\n\nArticle:\n\(body)"
        }
    }

    /// Kürzt am letzten Satzende im Budget, sonst an einer Wortgrenze.
    static func cut(_ text: String, to budget: Int) -> String {
        guard text.count > budget else { return text }
        let prefix = text.prefix(budget)
        if let end = prefix.lastIndex(where: { ".!?".contains($0) }), prefix.distance(from: prefix.startIndex, to: end) > budget / 2 {
            return String(prefix[...end])
        }
        let cut = prefix.lastIndex(where: \.isWhitespace) ?? prefix.endIndex
        return String(prefix[..<cut])
    }
}
