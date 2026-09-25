import Foundation
import Storage

public struct RankingWeights: Sendable, Hashable {
    public var interest = 0.45
    public var source = 0.25
    public var freshness = 0.20
    public var importance = 0.10

    public init() {}

    public static let `default` = RankingWeights()
}

/// Die vier Bestandteile des Scores, jeweils in [0, 1].
public struct ScoreComponents: Sendable, Hashable {
    public var interest: Double
    public var source: Double
    public var freshness: Double
    public var importance: Double

    public init(interest: Double, source: Double, freshness: Double, importance: Double) {
        self.interest = interest
        self.source = source
        self.freshness = freshness
        self.importance = importance
    }

    public func score(_ w: RankingWeights) -> Double {
        w.interest * interest + w.source * source + w.freshness * freshness + w.importance * importance
    }
}

public struct ScoredCandidate: Sendable, Hashable {
    public var candidate: BriefingCandidate
    public var components: ScoreComponents
    public var score: Double
}

/// Das Ranking als reine Funktion: Kandidaten und Signale rein, sortierte Liste raus.
public enum Ranker {
    public struct Signals: Sendable {
        /// Zentriertes Interessenprofil; ohne Profil ist das Interesse neutral.
        public var profile: [Float]?
        /// Quellen-Affinität je Quelle (siehe `SourceAffinity`); fehlende Quellen sind neutral.
        public var sourceAffinity: [Int64: Double]
        public var weights: RankingWeights

        public init(profile: [Float]? = nil, sourceAffinity: [Int64: Double] = [:], weights: RankingWeights = .default) {
            self.profile = profile
            self.sourceAffinity = sourceAffinity
            self.weights = weights
        }
    }

    public static let neutral = 0.5

    public static func rank(_ candidates: [BriefingCandidate], signals: Signals, now: Date) -> [ScoredCandidate] {
        let interest = interestScores(candidates, profile: signals.profile)
        return candidates
            .map { candidate in
                let components = ScoreComponents(
                    interest: interest[candidate.articleID] ?? neutral,
                    source: signals.sourceAffinity[candidate.sourceID] ?? neutral,
                    freshness: freshness(candidate, now: now),
                    importance: importance(clusterSourceCount: candidate.clusterSourceCount)
                )
                return ScoredCandidate(candidate: candidate, components: components, score: components.score(signals.weights))
            }
            .sorted { ($0.score, $0.candidate.publishedAt, $0.candidate.articleID) > ($1.score, $1.candidate.publishedAt, $1.candidate.articleID) }
    }

    /// Kosinus zum Profil, über die Kandidaten auf [0, 1] gestreckt (Rohwerte liegen eng beieinander).
    static func interestScores(_ candidates: [BriefingCandidate], profile: [Float]?) -> [Int64: Double] {
        guard let profile else { return [:] }
        let raw = candidates.compactMap { candidate in
            candidate.vector.map { (candidate.articleID, Double(VectorMath.dot($0, profile))) }
        }
        guard let low = raw.map(\.1).min(), let high = raw.map(\.1).max(), high > low else { return [:] }
        return Dictionary(uniqueKeysWithValues: raw.map { ($0.0, ($0.1 - low) / (high - low)) })
    }

    /// Exponentieller Abfall über die Lebensdauer: frisch 1, beim Ablauf ≈ 0,05.
    static func freshness(_ candidate: BriefingCandidate, now: Date) -> Double {
        let lifetime = max(candidate.expiresAt.timeIntervalSince(candidate.publishedAt), 1)
        let age = max(now.timeIntervalSince(candidate.publishedAt), 0)
        return exp(-3 * age / lifetime)
    }

    static func importance(clusterSourceCount: Int) -> Double {
        min(Double(max(clusterSourceCount, 1)) / 5, 1)
    }
}
