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
                        generating: GeneratedSummary.self,
                        options: GenerationOptions(temperature: 0.2, maximumResponseTokens: Self.maximumResponseTokens)
                    )
                    for try await snapshot in responses {
                        if let text = snapshot.content.text, !text.isEmpty {
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.failure(for: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func failure(for error: any Error) -> any Error {
        if error is CancellationError { return error }
        // Ab iOS 27 meldet das Framework Fehler zusätzlich über `LanguageModelError`.
        if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
            return switch error {
            case .guardrailViolation: SummaryFailure.guardrail
            case .refusal: SummaryFailure.refusal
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
        case .refusal: SummaryFailure.refusal
        case .exceededContextWindowSize: SummaryFailure.contextTooLong
        case .rateLimited: SummaryFailure.rateLimited
        case .concurrentRequests: SummaryFailure.busy
        case .unsupportedLanguageOrLocale: SummaryFailure.unsupportedLanguage
        case .assetsUnavailable: SummaryFailure.assetsUnavailable
        default: SummaryFailure.other(String(describing: error))
        }
    }
}

@Generable
struct GeneratedSummary {
    // Die Sprache geben die Anweisungen vor (siehe `instructions(for:)`).
    @Guide(description: "Three to four sentences of prose with the key points of the article, in the language the instructions ask for.")
    var text: String
}
