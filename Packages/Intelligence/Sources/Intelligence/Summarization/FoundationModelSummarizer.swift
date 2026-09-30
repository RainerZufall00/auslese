import Foundation
import FoundationModels

/// Zusammenfassungen mit Apples On-Device-Modell (Apple Intelligence). Nichts verlässt das Gerät.
public struct FoundationModelSummarizer: Summarizer {
    static let instructions = """
        Du fasst Nachrichtenartikel für eine Lese-App zusammen.
        Schreibe drei bis vier Sätze Fließtext auf Deutsch, auch wenn der Artikel in einer anderen Sprache ist.
        Nutze ausschließlich Informationen aus dem Artikel. Keine Wertung, keine Aufzählung, \
        keine Einleitung wie „Der Artikel“ oder „In diesem Text“.
        """

    /// Fürs Zusammenfassen gedacht: Nachrichten über Krieg oder Gewalt würden sonst oft blockiert.
    private var model: SystemLanguageModel {
        SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
    }

    /// Reicht für drei, vier Sätze; der Artikel selbst bekommt den Rest des Kontextfensters (siehe `SummaryInput`).
    static let maximumResponseTokens = 375

    public init() {}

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

    public var supportsGerman: Bool {
        model.supportedLanguages.contains { $0.languageCode?.identifier == "de" }
    }

    /// Tokens des Prompts – erst ab iOS 26.4 verfügbar.
    public func tokenCount(_ input: SummaryInput) async -> Int? {
        guard #available(iOS 26.4, macOS 26.4, *) else { return nil }
        return try? await model.tokenCount(for: input.prompt)
    }

    public func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error> {
        let model = model
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let session = LanguageModelSession(model: model, instructions: Self.instructions)
                    let responses = session.streamResponse(
                        to: input.prompt,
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
    @Guide(description: "Drei bis vier Sätze Fließtext auf Deutsch mit dem Wichtigsten aus dem Artikel.")
    var text: String
}
