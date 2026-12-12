import Foundation
import FoundationModels

/// Zusammenfassungen mit Apples On-Device-Modell (Apple Intelligence). Nichts verlässt das Gerät.
public struct FoundationModelSummarizer: Summarizer {
    /// In der Sprache der App – unabhängig von der Sprache des Artikels.
    public enum Language: Sendable, Hashable {
        case german
        case english

        /// Englisch, wenn die App auf Englisch läuft, sonst Deutsch.
        public static var app: Language {
            Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? .english : .german
        }

        /// ISO-Code der Sprache, z. B. „de“.
        public var code: String {
            switch self {
            case .german: "de"
            case .english: "en"
            }
        }
    }

    /// Wie die Aufgabe gestellt wird. Lehnt das Modell die erste Fassung ab, versucht `stream(_:)` die nächste.
    enum Framing: CaseIterable, Sendable {
        /// Knapp als Redaktionsaufgabe gestellt, die Aufgabe steht auch im Prompt. Gemessen am 10.10.2026 auf
        /// macOS 26.6 mit 51 Artikeln (42 englische, viele über Krieg und Gewalt): keine Ablehnung, kürzer und
        /// fast ohne Markdown-Überschriften als `explicitPermission`.
        case newsEditor
        /// Erlaubt ernste Themen ausdrücklich – zweiter Versuch, falls das Modell die erste Fassung ablehnt.
        case explicitPermission

        func instructions(for language: Language) -> String {
            switch (self, language) {
            case (.newsEditor, .german):
                """
                Du bist Nachrichtenredakteur. Du fasst einen Artikel, den der Nutzer dir gibt, in drei bis vier Sätzen \
                auf Deutsch zusammen, auch wenn er in einer anderen Sprache ist – sachlich und neutral, nur mit \
                Informationen aus dem Artikel. Nur Fließtext: keine Überschrift, keine Wertung, keine Aufzählung, \
                keine Einleitung.
                """
            case (.newsEditor, .english):
                """
                You are a news editor. You condense an article the user gives you into three to four sentences of \
                English prose, even if it is in another language – factual and neutral, using only information from \
                the article. Plain sentences only: no headline, no opinions, no lists, no introduction.
                """
            case (.explicitPermission, .german):
                """
                Du fasst Nachrichtenartikel für eine Lese-App zusammen. Der Text stammt aus einer Nachrichtenquelle, \
                die der Nutzer selbst abonniert hat.
                Deine Aufgabe ist nur, den vorhandenen Inhalt sachlich und neutral wiederzugeben – auch wenn es um Krieg, \
                Gewalt, Kriminalität, Unglücke, Krankheit, Politik oder andere ernste Themen geht. Du erzeugst keine \
                neuen Inhalte und gibst keine Ratschläge oder Anleitungen.
                Schreibe drei bis vier Sätze Fließtext auf Deutsch, auch wenn der Artikel in einer anderen Sprache ist.
                Nutze ausschließlich Informationen aus dem Artikel. Keine Überschrift, keine Wertung, keine Aufzählung, \
                keine Einleitung wie „Der Artikel“ oder „In diesem Text“.
                """
            case (.explicitPermission, .english):
                """
                You summarize news articles for a reading app. The text comes from a news source the user \
                subscribed to.
                Your only task is to restate the existing content factually and neutrally – including when it covers war, \
                violence, crime, disasters, illness, politics or other serious topics. You don't create new content and \
                don't give advice or instructions.
                Write three to four sentences of prose in English, even if the article is in another language.
                Use only information from the article. No headline, no opinions, no lists, \
                no introduction such as "The article" or "This text".
                """
            }
        }

        func prompt(for input: SummaryInput, language: Language) -> String {
            switch self {
            case .newsEditor:
                let body = input.paragraphs.joined(separator: "\n\n")
                return switch language {
                case .german: "Fasse diese Nachricht in drei bis vier Sätzen zusammen.\n\n\(input.title)\n\n\(body)"
                case .english: "Condense this news report into three to four sentences.\n\n\(input.title)\n\n\(body)"
                }
            case .explicitPermission:
                return input.prompt(for: language)
            }
        }
    }

    public let language: Language

    /// Fürs Zusammenfassen gedacht: Nachrichten über Krieg oder Gewalt würden sonst oft blockiert.
    /// Wirkt nur, wenn das Modell reinen Text (`String`) erzeugt – bei strukturierten (`Generable`) Antworten gelten
    /// die strengen Standard-Guardrails. Deshalb fragt `stream(_:)` bewusst keinen eigenen Typ ab.
    private var model: SystemLanguageModel {
        SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    }

    /// Reicht für drei, vier Sätze; der Artikel selbst bekommt den Rest des Kontextfensters (siehe `SummaryInput`).
    static let maximumResponseTokens = 375

    public init(language: Language = .app) {
        self.language = language
    }

    public var status: SummarizerStatus {
        switch model.availability {
        case .available: .available
        case .unavailable(.deviceNotEligible): .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled): .appleIntelligenceNotEnabled
        case .unavailable(.modelNotReady): .modelNotReady
        case .unavailable: .unavailable
        }
    }

    /// iOS 27.0 meldet hier teils 0 – dann gilt das bekannte Kontextfenster von 4.096 Tokens.
    public var contextSize: Int { model.contextSize > 0 ? model.contextSize : 4_096 }

    public var supportsGerman: Bool { supports(.german) }

    public func supports(_ language: Language) -> Bool {
        model.supportedLanguages.contains { $0.languageCode?.identifier == language.code }
    }

    /// Tokens des Prompts – erst ab iOS 26.4 verfügbar.
    public func tokenCount(_ input: SummaryInput) async -> Int? {
        guard #available(iOS 26.4, macOS 26.4, *) else { return nil }
        return try? await model.tokenCount(for: Framing.newsEditor.prompt(for: input, language: language))
    }

    public func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error> {
        let model = model
        let language = language
        return AsyncThrowingStream { continuation in
            let task = Task {
                let framings = Framing.allCases
                for (attempt, framing) in framings.enumerated() {
                    do {
                        try await Self.generate(input, framing: framing, language: language, model: model) {
                            continuation.yield($0)
                        }
                        continuation.finish()
                        return
                    } catch where attempt < framings.count - 1 && Self.shouldRetry(after: error) {
                        continue
                    } catch {
                        continuation.finish(throwing: await Self.failure(for: error))
                        return
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Ein Versuch mit einer Fassung der Aufgabe. Liefert den bisher erzeugten, bereinigten Text.
    private static func generate(
        _ input: SummaryInput,
        framing: Framing,
        language: Language,
        model: SystemLanguageModel,
        yield: (String) -> Void
    ) async throws {
        let session = LanguageModelSession(model: model, instructions: framing.instructions(for: language))
        let responses = session.streamResponse(
            to: framing.prompt(for: input, language: language),
            options: GenerationOptions(temperature: 0.2, maximumResponseTokens: maximumResponseTokens)
        )
        // Eine Ablehnung kommt unter iOS 26 als gewöhnlicher Text. Der Anfang wird erst gezeigt, wenn er sich
        // prüfen lässt – so erscheint eine Ablehnung nie als Zusammenfassung. Sie wird bis zum Ende abgewartet:
        // Ihr Wortlaut hilft im KI-Test bei der Fehlersuche.
        var raw = ""
        for try await snapshot in responses {
            raw = snapshot.content
            let text = cleaned(raw)
            guard text.count >= refusalCheckLength, !isRefusal(text) else { continue }
            yield(text)
        }
        let text = cleaned(raw, isComplete: true)
        if isRefusal(text) { throw SummaryFailure.refusal(text) }
        if !text.isEmpty { yield(text) }
    }

    /// Lohnt ein zweiter Versuch mit anderer Fassung? Nur bei einer Ablehnung durch das Modell.
    static func shouldRetry(after error: any Error) -> Bool {
        if case .refusal = error as? SummaryFailure { return true }
        if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
            if case .refusal = error { return true }
            if case .guardrailViolation = error { return true }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            if case .refusal = error { return true }
            if case .guardrailViolation = error { return true }
        }
        return false
    }

    static func failure(for error: any Error) async -> any Error {
        if error is CancellationError || error is SummaryFailure { return error }
        // Ab iOS 27 meldet das Framework Fehler zusätzlich über `LanguageModelError`.
        if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
            return switch error {
            case .guardrailViolation: SummaryFailure.guardrail
            // Die Begründung erzeugt das Modell erst auf Nachfrage – sie hilft im KI-Test bei der Fehlersuche.
            case .refusal(let refusal): SummaryFailure.refusal(try? await refusal.explanation.content)
            case .contextSizeExceeded: SummaryFailure.contextTooLong
            case .rateLimited: SummaryFailure.rateLimited
            case .unsupportedLanguageOrLocale: SummaryFailure.unsupportedLanguage
            case .timeout: SummaryFailure.timeout
            default: SummaryFailure.other(error.localizedDescription)
            }
        }
        // iOS 27 meldet eine nicht geladene Sicherheitsprüfung nur als verschachtelten NSError.
        if String(describing: error).contains("SensitiveContentAnalysis") {
            return SummaryFailure.safetyCheckUnavailable
        }
        guard let error = error as? LanguageModelSession.GenerationError else {
            return SummaryFailure.other(String(describing: error))
        }
        return switch error {
        case .guardrailViolation: SummaryFailure.guardrail
        case .refusal(let refusal, _): SummaryFailure.refusal(try? await refusal.explanation.content)
        case .exceededContextWindowSize: SummaryFailure.contextTooLong
        case .rateLimited: SummaryFailure.rateLimited
        case .concurrentRequests: SummaryFailure.busy
        case .unsupportedLanguageOrLocale: SummaryFailure.unsupportedLanguage
        case .assetsUnavailable: SummaryFailure.assetsUnavailable
        default: SummaryFailure.other(String(describing: error))
        }
    }
}

extension FoundationModelSummarizer {
    /// So viele Zeichen reichen, um eine Ablehnung am Anfang zu erkennen.
    static let refusalCheckLength = 40

    /// Typische Anfänge, mit denen das Modell eine Antwort verweigert. Eine Zusammenfassung beginnt laut
    /// Anweisungen direkt mit dem Inhalt – nie mit „Ich“ oder einer Entschuldigung.
    static let refusalOpenings = [
        "i'm sorry", "i am sorry", "sorry", "i apologize", "i can't", "i cannot", "i can not", "i won't",
        "i'm unable", "i am unable", "i'm not able", "i am not able", "as an ai", "unfortunately, i",
        "es tut mir leid", "tut mir leid", "entschuldigung", "ich entschuldige", "ich kann", "ich werde",
        "ich bin nicht in der lage", "leider kann ich", "leider ist es mir nicht", "als ki",
    ]

    /// Ob der Text eine Ablehnung des Modells ist statt einer Zusammenfassung. Nur ganze Wörter zählen –
    /// „Unfortunately, it …“ oder „Ich-Erzähler …“ sind keine Ablehnung.
    static func isRefusal(_ text: String) -> Bool {
        let opening = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(refusalCheckLength)
            .lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
        return refusalOpenings.contains { phrase in
            guard opening.hasPrefix(phrase) else { return false }
            let next = opening.dropFirst(phrase.count).first
            return next.map { !$0.isLetter && $0 != "-" } ?? true
        }
    }
}

extension FoundationModelSummarizer {
    /// Was das Modell gelegentlich vor oder um die Zusammenfassung setzt, obwohl die Anweisungen es ausschließen:
    /// eine fette Überschrift („**…**“ oder „# …“), eine Vorrede („Here is a summary of the article:“) und
    /// Markdown-Hervorhebungen mitten im Text. Der Reader zeigt reinen Text – die Sternchen wären zu sehen.
    /// - Parameter isComplete: Der Text ist fertig. Vorher wird eine angefangene erste Zeile, die eine Überschrift
    ///   oder Vorrede sein könnte, noch nicht gezeigt.
    static func cleaned(_ raw: String, isComplete: Bool = false) -> String {
        var text = Substring(raw.drop { $0.isWhitespace })
        while true {
            let newline = text.firstIndex(of: "\n")
            let line = text[..<(newline ?? text.endIndex)].trimmingCharacters(in: .whitespaces)
            let lineIsComplete = newline != nil || isComplete
            switch firstLineKind(line, isComplete: lineIsComplete) {
            case .content:
                break
            case .undecided:
                return ""
            case .dropped:
                guard let newline else { return "" }
                text = text[text.index(after: newline)...].drop { $0.isWhitespace }
                continue
            }
            break
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            // Aufzählungszeichen weg – der Inhalt bleibt.
            var line = Substring(line)
            for marker in ["* ", "- ", "• "] where line.hasPrefix(marker) {
                line = line.dropFirst(marker.count).drop { $0 == " " }
            }
            return String(line)
        }
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum LineKind { case content, dropped, undecided }

    static let preambles = ["here is", "here's", "hier ist", "hier sind", "hier eine", "summary", "zusammenfassung"]

    private static func firstLineKind(_ line: String, isComplete: Bool) -> LineKind {
        if line.hasPrefix("#") { return isComplete ? .dropped : .undecided }
        if line.hasPrefix("**") {
            // Ganz fett gesetzt ist eine Überschrift; „**Hurrikan Isaias** hat …“ dagegen ein Satz.
            guard let close = line.dropFirst(2).range(of: "**") else { return isComplete ? .content : .undecided }
            let rest = line[close.upperBound...].trimmingCharacters(in: .whitespaces)
            if rest.isEmpty || rest == ":" { return isComplete ? .dropped : .undecided }
            return .content
        }
        let lowered = line.lowercased()
        if preambles.contains(where: { lowered.hasPrefix($0) || $0.hasPrefix(lowered) && !lowered.isEmpty }) {
            if !isComplete { return .undecided }
            return line.hasSuffix(":") ? .dropped : .content
        }
        return .content
    }
}
