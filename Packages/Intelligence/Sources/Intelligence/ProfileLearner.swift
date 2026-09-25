import Foundation
import Storage

/// Das Interessenprofil als gleitender Mittelwert der Embeddings von Artikeln, mit denen der Nutzer etwas tut.
public enum ProfileLearner {
    /// Wie stark ein Signal das Profil verschiebt. Negative Werte schieben es weg.
    public static func weight(for type: InteractionType) -> Float? {
        switch type {
        case .impression: nil
        case .open: 0.05
        case .readComplete: 0.10
        case .save, .share: 0.15
        case .moreLikeThis: 0.25
        case .lessLikeThis: -0.15
        }
    }

    public static let learningTypes = InteractionType.allCases.filter { weight(for: $0) != nil }

    /// Kaltstart: Mittelwert der Embeddings der im Onboarding gewählten Interessen.
    public static func coldStart(seeds: [[Float]]) -> [Float]? {
        VectorMath.mean(seeds)
    }

    /// Ein Schritt des gleitenden Mittelwerts: `p + w · (v − p)`.
    public static func updated(_ profile: [Float]?, with vector: [Float], weight: Float) -> [Float]? {
        guard let profile, profile.count == vector.count else {
            return weight > 0 ? vector : profile
        }
        return zip(profile, vector).map { p, v in p + weight * (v - p) }
    }
}

public enum SourceAffinity {
    /// `(opens + 1) / (impressions + 2)`. Bei Eilmeldungen und Nachrichten reicht oft die Überschrift –
    /// dort zählt eine Impression ohne Klick nur schwach.
    public static func score(opens: Int, impressions: Int, velocity: Velocity) -> Double {
        let impressionWeight = velocity <= .news ? 0.3 : 1.0
        return min(1, (Double(opens) + 1) / (Double(impressions) * impressionWeight + 2))
    }
}
