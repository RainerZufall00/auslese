import Foundation
import Storage
import Testing
@testable import Intelligence

struct HygieneEvaluatorTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day: TimeInterval = 86400

    private func stats(
        id: Int64 = 1,
        role: SourceRole = .interest,
        mode: SourceMode = .normal,
        ageDays: Double = 100,
        lastNewDaysAgo: Double? = 1,
        health: SourceHealth = .healthy,
        failingDays: Double? = nil,
        impressions: Int = 0,
        opens: Int = 0,
        articles: Int = 10,
        previousOpens: Int = 0
    ) -> SourceStats {
        SourceStats(
            source: Source(
                id: id,
                feedURL: URL(string: "https://example.com/\(id)")!,
                title: "Quelle \(id)",
                role: role,
                mode: mode,
                lastNewArticleAt: lastNewDaysAgo.map { now.addingTimeInterval(-$0 * day) },
                health: health,
                failingSince: failingDays.map { now.addingTimeInterval(-$0 * day) },
                createdAt: now.addingTimeInterval(-ageDays * day)
            ),
            impressions: impressions,
            opens: opens,
            articles: articles,
            previousOpens: previousOpens
        )
    }

    private func kinds(_ stats: [SourceStats], excluding: Set<HygieneKey> = []) -> [HygieneKind] {
        HygieneEvaluator.evaluate(stats, excluding: excluding, now: now).map(\.kind)
    }

    @Test func oftenShownNeverOpenedSuggestsUnfollow() {
        #expect(kinds([stats(impressions: 25, opens: 0)]) == [.unfollow])
        #expect(kinds([stats(impressions: 25, opens: 1)]).isEmpty)
    }

    @Test func manyArticlesRarelyReadSuggestsHighlights() {
        #expect(kinds([stats(impressions: 5, opens: 2, articles: 100)]) == [.highlightsOnly])
        #expect(kinds([stats(mode: .highlights, impressions: 5, opens: 2, articles: 100)]).isEmpty)
    }

    @Test func inactiveOrBrokenSourcesSuggestRemoval() {
        #expect(kinds([stats(lastNewDaysAgo: 120)]) == [.remove])
        #expect(kinds([stats(health: .error, failingDays: 20)]) == [.remove])
        #expect(kinds([stats(health: .error, failingDays: 2)]).isEmpty)
    }

    @Test func persistentErrorsCountEvenForNewSources() {
        #expect(kinds([stats(ageDays: 16, health: .error, failingDays: 15)]) == [.remove])
    }

    @Test func newSourcesGetAGracePeriod() {
        #expect(kinds([stats(ageDays: 10, lastNewDaysAgo: 200, impressions: 50)]).isEmpty)
    }

    @Test func overviewSourcesOnlyOnStrongDrop() {
        #expect(kinds([stats(role: .overview, impressions: 100, opens: 0)]).isEmpty)
        #expect(kinds([stats(role: .overview, opens: 1, previousOpens: 10)]) == [.reviewOverview])
        #expect(kinds([stats(role: .overview, opens: 6, previousOpens: 10)]).isEmpty)
    }

    @Test func previouslySuggestedKindsAreSkipped() {
        let excluded: Set = [HygieneKey(sourceID: 1, kind: .unfollow)]
        #expect(kinds([stats(impressions: 25)], excluding: excluded).isEmpty)
    }

    @Test func prioritizesAndLimits() {
        let all = [
            stats(id: 1, impressions: 5, opens: 1, articles: 100),   // highlights
            stats(id: 2, impressions: 30),                           // unfollow
            stats(id: 3, lastNewDaysAgo: 100),                       // remove
            stats(id: 4, impressions: 40),                           // unfollow
        ]
        let result = HygieneEvaluator.evaluate(all, now: now)
        #expect(result.map(\.kind) == [.remove, .unfollow, .unfollow])
        #expect(result.map(\.sourceID) == [3, 2, 4])
    }
}
