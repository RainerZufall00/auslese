import FeedCore
import os
import Foundation
import Intelligence
import Storage

/// „Kurz gesagt“: Zusammenfassungen mit dem On-Device-Modell, gespeichert am Artikel.
extension AppModel {
    static func defaultSummarizer() -> any Summarizer {
        #if DEBUG
        // Im Simulator gibt es kein nutzbares Modell – mit `-demoSummaries` lässt sich die Oberfläche trotzdem ausprobieren.
        // `-demoSummaryFailures`: Jeder zweite Versuch scheitert – zum Ausprobieren von Hinweis und „Erneut versuchen“.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-demoSummaries") || arguments.contains("-demoSummaryFailures") {
            return DemoSummarizer(failsEveryOtherAttempt: arguments.contains("-demoSummaryFailures"))
        }
        #endif
        return FoundationModelSummarizer()
    }

    /// Ob für diesen Artikel eine Zusammenfassung entstehen kann – und wenn nicht, warum.
    enum SummaryCheck {
        case ready(SummaryInput)
        case skipped(String)
    }

    /// - Parameter retrying: Der Nutzer will es noch einmal versuchen – auch wenn ein früherer Versuch gescheitert ist.
    func summaryCheck(for item: ArticleItem, retrying: Bool = false) -> SummaryCheck {
        let article = item.article
        if !summariesEnabled { return .skipped(String(localized: "In den Einstellungen ausgeschaltet")) }
        if !summarizer.status.isAvailable { return .skipped(String(localized: "Modell nicht verfügbar")) }
        if article.summary != nil { return .skipped(String(localized: "Gespeicherte Zusammenfassung")) }
        if article.summaryAttemptedAt != nil, !retrying { return .skipped(String(localized: "Früher abgelehnt")) }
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

    func summaryInput(for item: ArticleItem, retrying: Bool = false) -> SummaryInput? {
        if case .ready(let input) = summaryCheck(for: item, retrying: retrying) { input } else { nil }
    }

    /// Apple Intelligence wäre da, die Quelle liefert hier aber zu wenig Text – meist nur einen Anriss oder einen
    /// Bezahlartikel. Dann bietet der Reader an, ihr zu entfolgen. Echte Kurzmeldungen und fehlendes Netz zählen nicht.
    func lacksTextForSummary(_ item: ArticleItem) -> Bool {
        let article = item.article
        guard summariesEnabled, summarizer.status.isAvailable, article.summary == nil, !article.isNonArticle,
              article.fullTextFailure != .short, article.fullTextFailure != .offline
        else { return false }
        return summaryInput(for: item, retrying: true) == nil
    }

    /// Ein früherer Versuch ist gescheitert, ein neuer wäre aber möglich – dann bietet der Reader einen Knopf an.
    func canRetrySummary(for item: ArticleItem) -> Bool {
        item.article.summary == nil && item.article.summaryAttemptedAt != nil && summaryInput(for: item, retrying: true) != nil
    }

    /// Streamt die Zusammenfassung und speichert sie am Ende. Dauerhafte Fehlschläge (Guardrail, Ablehnung …)
    /// werden vermerkt, damit es nicht bei jedem Öffnen erneut versucht wird; vorübergehende (Drosselung) nicht.
    func streamSummary(for item: ArticleItem, retrying: Bool = false) -> AsyncThrowingStream<String, any Error>? {
        guard let id = item.article.id, let input = summaryInput(for: item, retrying: retrying) else { return nil }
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
    /// Kurz und verständlich für den Hinweis im Reader.
    var notice: String {
        switch self {
        case .rateLimited, .busy: String(localized: "Apple Intelligence ist gerade ausgelastet.")
        case .assetsUnavailable, .safetyCheckUnavailable: String(localized: "Apple Intelligence ist noch nicht bereit.")
        case .guardrail, .refusal: String(localized: "Apple Intelligence hat diesen Artikel nicht zusammengefasst.")
        case .contextTooLong: String(localized: "Der Artikel ist zu lang für eine Zusammenfassung.")
        case .unsupportedLanguage: String(localized: "Die Sprache dieses Artikels wird nicht unterstützt.")
        case .timeout, .other: String(localized: "Die Zusammenfassung wurde abgebrochen.")
        }
    }

    /// Hat ein neuer Versuch eine Chance? Zu lang oder falsche Sprache bleibt es auch beim zweiten Mal.
    var isRetryable: Bool {
        switch self {
        case .contextTooLong, .unsupportedLanguage: false
        default: true
        }
    }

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
    var failsEveryOtherAttempt = false
    private static let attempts = OSAllocatedUnfairLock(initialState: 0)

    var status: SummarizerStatus { .available }

    func stream(_ input: SummaryInput) -> AsyncThrowingStream<String, any Error> {
        let attempt = Self.attempts.withLock { count in
            count += 1
            return count
        }
        let fails = failsEveryOtherAttempt && attempt.isMultiple(of: 2) == false
        return AsyncThrowingStream { continuation in
            let task = Task {
                try? await Task.sleep(for: .seconds(2))
                if fails {
                    continuation.finish(throwing: SummaryFailure.rateLimited)
                    return
                }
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
