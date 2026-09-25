import Foundation
import Storage
import Testing
@testable import Intelligence

struct VectorMathTests {
    @Test func centeringRemovesTheCommonDirection() {
        // Beide Vektoren teilen einen großen gemeinsamen Anteil – roh fast identisch, zentriert gegensätzlich.
        let a: [Float] = [10, 1, 0]
        let b: [Float] = [10, 0, 1]
        #expect(VectorMath.cosine(a, b) > 0.98)
        let mean = VectorMath.mean([a, b])
        let ca = VectorMath.centered(a, mean: mean)
        let cb = VectorMath.centered(b, mean: mean)
        #expect(VectorMath.dot(ca, cb) < -0.99)
        #expect(abs(VectorMath.dot(ca, ca) - 1) < 0.0001)
    }
}

struct RankerTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func candidate(_ id: Int64, source: Int64 = 1, ageHours: Double = 1, lifetimeHours: Double = 8, vector: [Float]? = nil, clusterSources: Int = 1) -> BriefingCandidate {
        let published = now.addingTimeInterval(-ageHours * 3600)
        return BriefingCandidate(
            articleID: id, sourceID: source, role: .interest, mode: .normal,
            publishedAt: published, expiresAt: published.addingTimeInterval(lifetimeHours * 3600),
            vector: vector, clusterSourceCount: clusterSources
        )
    }

    @Test func weightsMatchTheStartFormula() {
        let components = ScoreComponents(interest: 1, source: 1, freshness: 1, importance: 1)
        #expect(abs(components.score(.default) - 1) < 1e-9)
        #expect(abs(ScoreComponents(interest: 1, source: 0, freshness: 0, importance: 0).score(.default) - 0.45) < 1e-9)
    }

    @Test func freshnessDecaysOverTheLifetime() {
        #expect(Ranker.freshness(candidate(1, ageHours: 0), now: now) == 1)
        let atExpiry = Ranker.freshness(candidate(1, ageHours: 8, lifetimeHours: 8), now: now)
        #expect(atExpiry < 0.06 && atExpiry > 0.04)
        // Gleiches Alter, längere Lebensdauer (Essay) → frischer.
        #expect(Ranker.freshness(candidate(1, ageHours: 4, lifetimeHours: 72), now: now)
            > Ranker.freshness(candidate(1, ageHours: 4, lifetimeHours: 8), now: now))
    }

    @Test func importanceSaturatesAtFiveSources() {
        #expect(Ranker.importance(clusterSourceCount: 1) == 0.2)
        #expect(Ranker.importance(clusterSourceCount: 5) == 1)
        #expect(Ranker.importance(clusterSourceCount: 9) == 1)
    }

    @Test func interestIsStretchedAcrossCandidates() {
        let scores = Ranker.interestScores(
            [candidate(1, vector: [1, 0]), candidate(2, vector: [0.6, 0.8]), candidate(3, vector: [0, 1]), candidate(4)],
            profile: [1, 0]
        )
        #expect(scores[1] == 1)
        #expect(scores[3] == 0)
        #expect(scores[4] == nil) // ohne Embedding: neutral
    }

    @Test func sourceAffinityWeighsNewsImpressionsLess() {
        #expect(SourceAffinity.score(opens: 0, impressions: 0, velocity: .article) == 0.5)
        let news = SourceAffinity.score(opens: 1, impressions: 20, velocity: .news)
        let essay = SourceAffinity.score(opens: 1, impressions: 20, velocity: .essay)
        #expect(news > essay)
    }
}

struct ProfileLearnerTests {
    @Test func movesTowardsReadArticles() throws {
        let profile: [Float] = [1, 0]
        let updated = try #require(ProfileLearner.updated(profile, with: [0, 1], weight: 0.1))
        #expect(abs(updated[0] - 0.9) < 1e-6 && abs(updated[1] - 0.1) < 1e-6)
    }

    @Test func negativeSignalsPushAway() throws {
        let updated = try #require(ProfileLearner.updated([1, 0], with: [0, 1], weight: -0.15))
        #expect(updated[1] < 0)
    }

    @Test func firstPositiveSignalStartsTheProfile() {
        #expect(ProfileLearner.updated(nil, with: [0, 1], weight: 0.1) == [0, 1])
        #expect(ProfileLearner.updated(nil, with: [0, 1], weight: -0.1) == nil)
    }

    @Test func impressionsDoNotTeach() {
        #expect(ProfileLearner.weight(for: .impression) == nil)
        #expect(!ProfileLearner.learningTypes.contains(.impression))
        #expect(ProfileLearner.weight(for: .moreLikeThis)! > ProfileLearner.weight(for: .open)!)
    }
}

struct ClustererTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: Int64, _ vector: [Float], _ text: String, hoursAgo: Double = 1, cluster: Int64? = nil) -> Clusterer.Item {
        Clusterer.Item(
            id: id,
            publishedAt: now.addingTimeInterval(-hoursAgo * 3600),
            vector: VectorMath.normalized(vector),
            stems: Keywords.stems(text),
            clusterID: cluster
        )
    }

    @Test func keywordsMatchInflections() {
        let a = Keywords.stems("Netanjahu-Rede bei UN: Diplomaten verlassen Saal")
        let b = Keywords.stems("Netanjahus Rede: Zahlreiche Diplomaten verlassen die Vollversammlung")
        #expect(a.intersection(b).isSuperset(of: ["netan", "diplo", "verla"]))
        #expect(!Keywords.stems("Das wurde nicht gegen diese Leute").contains("wurde"))
    }

    @Test func sameStoryNeedsSimilarityKeywordsAndTime() {
        let a = item(1, [1, 0.1], "Staatsanwaltschaft Dortmund ermittelt gegen 105-jährigen NS-Wachmann")
        let b = item(2, [1, 0.15], "NS-Verbrechen: Staatsanwaltschaft Dortmund ermittelt gegen 105-Jährige")
        #expect(Clusterer.isSameStory(a, b))

        // Gleiches Thema (Ähnlichkeit ≈ 0,86 wie in echten Feeds), aber keine gemeinsamen Namen: kein Cluster.
        let c = item(3, [1, 0.6], "Finally have my family using my server!")
        let d = item(4, [1, 0], "Debugging Ubiquiti 5G backup on AT&T")
        #expect(!Clusterer.isSameStory(c, d))

        // Zu weit auseinander.
        let old = item(5, [1, 0.1], "Staatsanwaltschaft Dortmund ermittelt gegen 105-jährigen NS-Wachmann", hoursAgo: 60)
        #expect(!Clusterer.isSameStory(a, old))
    }

    @Test func newArticlesJoinExistingClustersOrFormNewOnes() {
        let text = "Schneider Electric übernimmt Smart-Home-Spezialist Shelly"
        let existing = [
            item(1, [1, 0], text, cluster: 42),
            item(2, [0, 1], "Kommunalwahl in Bremen: Ergebnisse und Reaktionen"),
        ]
        let new = [
            item(3, [0.98, 0.05], "Smart-Home: Schneider Electric übernimmt Shelly Group"),
            item(4, [0.05, 1], "Bremen: Kommunalwahl bringt knappe Ergebnisse"),
            item(5, [0.7, -0.7], "Ganz etwas anderes über Maultaschen"),
        ]
        let plan = Clusterer.plan(new: new, existing: existing)
        #expect(plan.joins == [3: 42])
        #expect(plan.newClusters == [[2, 4]])
    }
}
