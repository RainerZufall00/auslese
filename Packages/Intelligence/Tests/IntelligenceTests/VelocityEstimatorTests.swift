import Foundation
import Storage
import Testing
@testable import Intelligence

struct VelocityEstimatorTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func dates(every interval: TimeInterval, count: Int = 10) -> [Date] {
        (0..<count).map { now.addingTimeInterval(-Double($0) * interval) }
    }

    static let frequencies: [(TimeInterval, Velocity)] = [
        (300, .news),
        (1800, .news),
        (7200, .news),
        (36000, .article),
        (259_200, .essay),
        (1_209_600, .evergreen),
    ]

    @Test(arguments: frequencies)
    func estimatesFromPostingFrequency(interval: TimeInterval, expected: Velocity) {
        #expect(VelocityEstimator.estimate(publishDates: dates(every: interval)) == expected)
    }

    @Test func needsEnoughHistory() {
        #expect(VelocityEstimator.estimate(publishDates: dates(every: 3600, count: 2)) == nil)
    }

    @Test func medianIgnoresOutliers() {
        // Ein einzelner langer Abstand (z. B. Wochenende) verändert die Einschätzung nicht.
        var history = dates(every: 3600, count: 9)
        history.append(now.addingTimeInterval(-30 * 86400))
        #expect(VelocityEstimator.estimate(publishDates: history.shuffled()) == .news)
    }

    @Test func longTextsLiveLonger() {
        #expect(VelocityEstimator.velocity(for: .news, wordCount: 300) == .news)
        #expect(VelocityEstimator.velocity(for: .news, wordCount: 900) == .article)
        #expect(VelocityEstimator.velocity(for: .news, wordCount: 2000) == .essay)
        #expect(VelocityEstimator.velocity(for: .essay, wordCount: 5000) == .evergreen)
    }

    @Test func expiryClampsFutureDates() {
        let future = now.addingTimeInterval(86400)
        let expiry = VelocityEstimator.expiresAt(publishedAt: future, base: .breaking, wordCount: 0, now: now)
        #expect(expiry == now.addingTimeInterval(3 * 3600))
    }
}

struct ReadingHeuristicsTests {
    @Test func theClockOnlyRunsWhileTheArticleIsOnScreen() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = ReadingClock()
        #expect(clock.elapsed(at: start) == 0)
        clock.setRunning(true, at: start)
        clock.setRunning(true, at: start.addingTimeInterval(5))
        clock.setRunning(false, at: start.addingTimeInterval(8))
        // Über Nacht gesperrt.
        clock.setRunning(false, at: start.addingTimeInterval(30_000))
        #expect(clock.elapsed(at: start.addingTimeInterval(30_000)) == 8)
        clock.setRunning(true, at: start.addingTimeInterval(30_000))
        #expect(clock.elapsed(at: start.addingTimeInterval(30_004)) == 12)
    }

    @Test func shortArticlesNeedMinimumDwell() {
        #expect(!ReadingHeuristics.isReadComplete(dwellSeconds: 10, wordCount: 50))
        #expect(ReadingHeuristics.isReadComplete(dwellSeconds: 20, wordCount: 50))
    }

    @Test func longArticlesNeedHalfTheReadingTime() {
        // 2000 Wörter ≈ 10 Minuten.
        #expect(!ReadingHeuristics.isReadComplete(dwellSeconds: 240, wordCount: 2000))
        #expect(ReadingHeuristics.isReadComplete(dwellSeconds: 300, wordCount: 2000))
    }

    @Test func scrollingToTheEndCountsUnlessSkimmed() {
        #expect(ReadingHeuristics.isReadComplete(dwellSeconds: 150, wordCount: 2000, reachedEnd: true))
        #expect(!ReadingHeuristics.isReadComplete(dwellSeconds: 30, wordCount: 2000, reachedEnd: true))
        #expect(!ReadingHeuristics.isReadComplete(dwellSeconds: 5, wordCount: 50, reachedEnd: true))
    }
}
