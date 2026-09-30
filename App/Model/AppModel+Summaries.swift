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

    /// Ob für diesen Artikel eine Zusammenfassung entstehen kann – und wenn nicht, warum.
    enum SummaryCheck {
        case ready(SummaryInput)
        case skipped(String)
    }

    func summaryCheck(for item: ArticleItem) -> SummaryCheck {
        let article = item.article
        if !summariesEnabled { return .skipped(String(localized: "In den Einstellungen ausgeschaltet")) }
        if !summarizer.status.isAvailable { return .skipped(String(localized: "Modell nicht verfügbar")) }
        if article.summary != nil { return .skipped(String(localized: "Gespeicherte Zusammenfassung")) }
        if article.summaryAttemptedAt != nil { return .skipped(String(localized: "Früher abgelehnt")) }
        if article.isNonArticle { return .skipped(String(localized: "Kein eigener Artikel")) }
        guard let html = article.readableContent else { return .skipped(String(localized: "Kein Text")) }
        let paragraphs = summaryParagraphs(of: article, html: html)
        guard let input = SummaryInput.make(title: article.title, paragraphs: paragraphs) else {
            let words = paragraphs.reduce(0) { $0 + HTMLText.wordCount(of: $1) }
            return .skipped(String(localized: "Zu wenig Text (\(words) Wörter)"))
        }
        return .ready(input)
    }

    /// Das Zerlegen des HTML kostet bei langen Artikeln spürbar Zeit – der Reader fragt beim Öffnen mehrmals nach.
    private func summaryParagraphs(of article: Article, html: String) -> [String] {
        let key = "\(article.id ?? 0)|\(html.utf8.count)"
        if let cached = summaryParagraphsCache, cached.key == key { return cached.paragraphs }
        let paragraphs = HTMLText.paragraphs(from: html)
        summaryParagraphsCache = (key, paragraphs)
        return paragraphs
    }

    func summaryInput(for item: ArticleItem) -> SummaryInput? {
        if case .ready(let input) = summaryCheck(for: item) { input } else { nil }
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
