import Foundation
import Storage

/// Schätzt die Lebensdauer von Artikeln – pro Quelle aus der Posting-Frequenz, pro Artikel über die Textlänge.
public enum VelocityEstimator {
    /// Mindestanzahl an Veröffentlichungsdaten für eine Schätzung.
    public static let minimumSampleSize = 3

    /// Startwert einer Quelle aus dem Median-Abstand zwischen Veröffentlichungen.
    /// Liefert `nil`, wenn die Historie zu kurz ist.
    public static func estimate(publishDates: [Date]) -> Velocity? {
        guard publishDates.count >= minimumSampleSize else { return nil }
        let sorted = publishDates.sorted()
        let gaps = zip(sorted.dropFirst(), sorted).map { $0.timeIntervalSince($1) }
        let median = gaps.sorted()[gaps.count / 2]

        // Eine hohe Frequenz verrät nur „Nachrichtenportal“, nicht „Eilmeldung“ – und die Feed-Historie großer
        // Portale umfasst oft nur wenige Stunden. Darum nie automatisch „Breaking“; das bleibt der manuellen
        // Überschreibung (und später einer Klassifizierung pro Artikel) vorbehalten.
        switch median {
        case ..<(3 * 3600): return .news
        case ..<(24 * 3600): return .article
        case ..<(7 * 86400): return .essay
        default: return .evergreen
        }
    }

    /// Korrektur pro Artikel: Lange Texte leben länger als die Quelle vorgibt, kurze nie kürzer.
    public static func velocity(for base: Velocity, wordCount: Int) -> Velocity {
        switch wordCount {
        case 1500...: base.shifted(by: 2)
        case 700...: base.shifted(by: 1)
        default: base
        }
    }

    /// Ablaufzeitpunkt eines Artikels. Datumsangaben aus der Zukunft werden auf `now` begrenzt.
    public static func expiresAt(publishedAt: Date, base: Velocity, wordCount: Int, now: Date = .now) -> Date {
        let published = min(publishedAt, now)
        return published.addingTimeInterval(velocity(for: base, wordCount: wordCount).lifetime)
    }
}
