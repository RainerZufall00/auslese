import FeedCore
import Foundation
import Intelligence
import Storage

/// „Kurz gesagt“: Zusammenfassungen mit dem On-Device-Modell, gespeichert am Artikel.
extension AppModel {
    static func defaultSummarizer() -> any Summarizer {
        #if DEBUG
        // Im Simulator gibt es kein nutzbares Modell – mit `-demoSummaries` lässt sich die Oberfläche trotzdem ausprobieren.
        if ProcessInfo.processInfo.arguments.contains("-demoSummaries") { return DemoSummarizer() }
        #endif
        return FoundationModelSummarizer()
    }

    /// Ob für diesen Artikel eine Zusammenfassung entstehen kann – und aus welchem Text.
    func summaryInput(for item: ArticleItem) -> SummaryInput? {
        let article = item.article
        guard summariesEnabled, summarizer.status.isAvailable,
              article.summary == nil, article.summaryAttemptedAt == nil, !article.isNonArticle,
              let html = article.readableContent
        else { return nil }
        return SummaryInput.make(title: article.title, paragraphs: HTMLText.paragraphs(from: html))
    }

    /// Streamt die Zusammenfassung und speichert sie am Ende. Dauerhafte Fehlschläge (Guardrail, Ablehnung …)
    /// werden vermerkt, damit es nicht bei jedem Öffnen erneut versucht wird; vorübergehende (Drosselung) nicht.
    func streamSummary(for item: ArticleItem) -> AsyncThrowingStream<String, any Error>? {
        guard let id = item.article.id, let input = summaryInput(for: item) else { return nil }
        let partials = summarizer.stream(input)
        let database = database
        return AsyncThrowingStream { continuation in
            let task = Task {
                var text: String?
                do {
                    for try await partial in partials {
                        text = partial
                        continuation.yield(partial)
                    }
                    let summary = text?.trimmingCharacters(in: .whitespacesAndNewlines)
                    try? await database.saveSummary(articleID: id, summary: summary?.isEmpty == false ? summary : nil)
                    continuation.finish()
                } catch let failure as SummaryFailure where failure.isPermanent {
                    try? await database.saveSummary(articleID: id, summary: nil)
                    continuation.finish(throwing: failure)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension SummaryFailure {
    /// Lohnt ein neuer Versuch später nicht?
    var isPermanent: Bool {
        switch self {
        case .guardrail, .refusal, .contextTooLong, .unsupportedLanguage: true
        case .rateLimited, .busy, .timeout, .assetsUnavailable, .safetyCheckUnavailable, .other: false
        }
    }
}

#if DEBUG
/// Tut so, als fasse es zusammen: die ersten Sätze des Artikels, Wort für Wort mit realistischer Verzögerung.
struct DemoSummarizer: Summarizer {
    var status: SummarizerStatus { .available }

    func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                try? await Task.sleep(for: .seconds(2))
                let sentences = input.paragraphs.joined(separator: " ").split(separator: ".").prefix(2)
                let words = (sentences.joined(separator: ".") + ".").split(separator: " ")
                var text = ""
                for word in words {
                    guard !Task.isCancelled else { return }
                    text += (text.isEmpty ? "" : " ") + word
                    continuation.yield(text)
                    try? await Task.sleep(for: .milliseconds(60))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
