import Foundation
import Storage

/// Wöchentliche Quellen-Hygiene über einfache Zähler der letzten 30 Tage.
/// Macht nur Vorschläge – entfernt oder ändert nie selbst etwas.
public enum HygieneEvaluator {
    public struct Thresholds: Sendable, Hashable {
        /// Neue Quellen bekommen erst nach dieser Zeit Engagement-basierte Vorschläge.
        public var gracePeriod: TimeInterval = 30 * 86400
        /// „Oft gezeigt, nie geöffnet“.
        public var unfollowMinImpressions = 20
        /// „Viele Artikel, selten gelesen“.
        public var highlightsMinArticles = 60
        public var highlightsMaxOpenRate = 0.05
        /// „90 Tage nichts Neues“.
        public var inactivity: TimeInterval = 90 * 86400
        /// „Dauerhafte Fehler“.
        public var persistentFailure: TimeInterval = 14 * 86400
        /// „Stark abgesunken“: vorher mindestens so viele Öffnungen …
        public var overviewMinPreviousOpens = 5
        /// … und jetzt höchstens dieser Anteil davon.
        public var overviewDropRatio = 0.25
        /// Höchstens so viele neue Vorschläge pro Auswertung.
        public var maxSuggestions = 3

        public init() {}
    }

    public static func evaluate(
        _ stats: [SourceStats],
        excluding excluded: Set<HygieneKey> = [],
        thresholds: Thresholds = Thresholds(),
        now: Date = .now
    ) -> [HygieneSuggestion] {
        let suggestions = stats.compactMap { stat -> (HygieneSuggestion, Int)? in
            guard let sourceID = stat.source.id,
                  let kind = kind(for: stat, thresholds: thresholds, now: now),
                  !excluded.contains(HygieneKey(sourceID: sourceID, kind: kind))
            else { return nil }
            return (HygieneSuggestion(sourceID: sourceID, kind: kind, createdAt: now), priority(kind))
        }
        return suggestions
            .sorted { $0.1 < $1.1 }
            .prefix(thresholds.maxSuggestions)
            .map(\.0)
    }

    /// Der wichtigste zutreffende Vorschlag für eine Quelle.
    static func kind(for stat: SourceStats, thresholds t: Thresholds, now: Date) -> HygieneKind? {
        let source = stat.source

        if source.health == .error,
           let failingSince = source.failingSince,
           now.timeIntervalSince(failingSince) >= t.persistentFailure {
            return .remove
        }

        guard now.timeIntervalSince(source.createdAt) >= t.gracePeriod else { return nil }

        let lastActivity = source.lastNewArticleAt ?? source.createdAt
        if now.timeIntervalSince(lastActivity) >= t.inactivity {
            return .remove
        }

        switch source.role {
        case .interest:
            if stat.impressions >= t.unfollowMinImpressions && stat.opens == 0 {
                return .unfollow
            }
            if source.mode == .normal,
               stat.articles >= t.highlightsMinArticles,
               Double(stat.opens) / Double(stat.articles) < t.highlightsMaxOpenRate {
                return .highlightsOnly
            }
        case .overview:
            // Überschriften allein sind bei Überblicksquellen oft genug – nur ein starker Rückgang zählt.
            if stat.previousOpens >= t.overviewMinPreviousOpens,
               Double(stat.opens) <= Double(stat.previousOpens) * t.overviewDropRatio {
                return .reviewOverview
            }
        }
        return nil
    }

    private static func priority(_ kind: HygieneKind) -> Int {
        switch kind {
        case .remove: 0
        case .unfollow: 1
        case .reviewOverview: 2
        case .highlightsOnly: 3
        }
    }
}
