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

        var code: String {
            switch self {
            case .german: "de"
            case .english: "en"
            }
        }
    }

    /// Stellt klar, dass nur ein vorhandener Nachrichtentext wiedergegeben wird – auch bei ernsten Themen. Das ist genau
    /// der Fall, für den `permissiveContentTransformations` gedacht ist, und senkt die Zahl der Ablehnungen durch das Modell.
    /// Den Guardrail-Filter selbst beeinflusst die Anweisung nicht.
    static func instructions(for language: Language) -> String {
        switch language {
        case .german:
            """
            Du fasst Nachrichtenartikel für eine Lese-App zusammen. Der Text stammt aus einer Nachrichtenquelle, \
            die der Nutzer selbst abonniert hat.
            Deine Aufgabe ist nur, den vorhandenen Inhalt sachlich und neutral wiederzugeben – auch wenn es um Krieg, \
            Gewalt, Kriminalität, Unglücke, Krankheit, Politik oder andere ernste Themen geht. Du erzeugst keine \
            neuen Inhalte und gibst keine Ratschläge oder Anleitungen.
            Schreibe drei bis vier Sätze Fließtext auf Deutsch, auch wenn der Artikel in einer anderen Sprache ist.
            Nutze ausschließlich Informationen aus dem Artikel. Keine Wertung, keine Aufzählung, \
            keine Einleitung wie „Der Artikel“ oder „In diesem Text“.
            """
        case .english:
            """
            You summarize news articles for a reading app. The text comes from a news source the user \
            subscribed to.
            Your only task is to restate the existing content factually and neutrally – including when it covers war, \
            violence, crime, disasters, illness, politics or other serious topics. You don't create new content and \
            don't give advice or instructions.
            Write three to four sentences of prose in English, even if the article is in another language.
            Use only information from the article. No opinions, no lists, \
            no introduction such as "The article" or "This text".
            """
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
        return try? await model.tokenCount(for: input.prompt(for: language))
    }

    public func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error> {
        let model = model
        let instructions = Self.instructions(for: language)
        let prompt = input.prompt(for: language)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(model: model, instructions: instructions)
                    let responses = session.streamResponse(
                        to: prompt,
                        options: GenerationOptions(temperature: 0.2, maximumResponseTokens: Self.maximumResponseTokens)
                    )
                    // Eine Ablehnung kommt hier als gewöhnlicher Text. Der Anfang wird erst gezeigt, wenn er sich
                    // prüfen lässt – so erscheint eine Ablehnung nie als Zusammenfassung.
                    var text = ""
                    for try await snapshot in responses {
                        text = snapshot.content
                        // Eine Ablehnung bis zum Ende abwarten: Ihr Wortlaut hilft im KI-Test bei der Fehlersuche.
                        guard text.count >= Self.refusalCheckLength, !Self.isRefusal(text) else { continue }
                        continuation.yield(text)
                    }
                    if Self.isRefusal(text) { throw SummaryFailure.refusal(text) }
                    if !text.isEmpty, text.count < Self.refusalCheckLength { continuation.yield(text) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.failure(for: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func failure(for error: any Error) -> any Error {
        if error is CancellationError || error is SummaryFailure { return error }
        // Ab iOS 27 meldet das Framework Fehler zusätzlich über `LanguageModelError`.
        if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
            return switch error {
            case .guardrailViolation: SummaryFailure.guardrail
            case .refusal: SummaryFailure.refusal(nil)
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
        case .refusal: SummaryFailure.refusal(nil)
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
