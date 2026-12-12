import Storage
import SwiftUI

/// Was die Tageslage unter einer Überschrift zeigt (siehe `AppModel+Daily`).
enum DailySummary: Equatable {
    case summary(String)
    /// Entsteht gerade – leer, solange das erste Wort fehlt.
    case drafting(String)
    /// Keine Zusammenfassung (zu wenig Text, Bezahlartikel, abgelehnt): der Anriss aus dem Feed.
    case excerpt(String)

    static func of(_ item: BriefingItem, drafts: [Int64: String]) -> DailySummary? {
        if let summary = item.article.summary { return .summary(summary) }
        if let draft = drafts[item.id] { return .drafting(draft) }
        if let excerpt = item.article.excerpt, excerpt != item.article.title { return .excerpt(excerpt) }
        return nil
    }
}

/// Die Zusammenfassung unter der Überschrift – vollständig, ohne Kürzen.
struct DailySummaryText: View {
    let summary: DailySummary

    var body: some View {
        switch summary {
        case .summary(let text):
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        case .drafting(let text) where text.isEmpty:
            Label("Wird zusammengefasst …", systemImage: "sparkles")
                .font(.callout)
                .foregroundStyle(.secondary)
                .symbolEffect(.pulse)
        case .drafting(let text):
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        case .excerpt(let text):
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(4)
        }
    }
}

/// Unter der Tageslage: woher die Texte kommen.
struct DailyBriefingNote: View {
    var body: some View {
        Label("Automatisch erstellt · kann Fehler enthalten", systemImage: "sparkles")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

extension BriefingSectionHeader {
    /// - Parameter openDaily: Mit Tageslage: öffnet „Kurz gefasst“.
    static func topStories(openDaily: (() -> Void)?) -> BriefingSectionHeader {
        BriefingSectionHeader(
            title: "Das Wichtigste",
            subtitle: "Was deine Redaktionen gerade oben führen",
            systemImage: "newspaper",
            action: openDaily.map { BriefingSectionHeader.Action(title: "Kurz gefasst", systemImage: "text.quote", perform: $0) }
        )
    }
}
