import Foundation
import Storage
import Testing
@testable import Intelligence

struct BriefingChangeTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func entries(top: [Int64] = [], forYou: [Int64] = [], more: [Int64] = []) -> [BriefingEntry] {
        BriefingSelection(
            topStories: top.map { BriefingPick(articleID: $0) },
            forYou: forYou.map { BriefingPick(articleID: $0) },
            more: more.map { BriefingPick(articleID: $0) }
        ).entries(generatedAt: now)
    }

    @Test func countsNewArticlesAtTheTop() {
        let current = entries(top: [1, 2], forYou: [3, 4], more: [5])
        let next = entries(top: [1, 6], forYou: [3, 7, 8], more: [2, 4])
        #expect(BriefingChange(current: current, next: next)?.newArticles == 3)
    }

    @Test func movingUpFromMoreCountsAsNew() {
        let current = entries(forYou: [1], more: [2])
        let next = entries(forYou: [2, 1])
        #expect(BriefingChange(current: current, next: next)?.newArticles == 1)
    }

    @Test func removalsReorderingAndMoreAreChangesWithoutNewArticles() {
        let current = entries(top: [1, 2], forYou: [3, 4])
        #expect(BriefingChange(current: current, next: entries(top: [2], forYou: [3, 4]))?.newArticles == 0)
        #expect(BriefingChange(current: current, next: entries(top: [1, 2], forYou: [4, 3]))?.newArticles == 0)
        #expect(BriefingChange(current: current, next: entries(top: [1, 2], forYou: [3, 4], more: [9]))?.newArticles == 0)
    }

    @Test func samePlacesAreNoChange() {
        let current = entries(top: [1], forYou: [2], more: [3])
        let next = BriefingSelection(
            topStories: [BriefingPick(articleID: 1, reason: .sourcesReporting(4), clusterSize: 4)],
            forYou: [BriefingPick(articleID: 2, reason: .fresh)],
            more: [BriefingPick(articleID: 3)]
        ).entries(generatedAt: now.addingTimeInterval(600))
        #expect(BriefingChange(current: current, next: next) == nil)
    }

    @Test func emptyBriefingHasNothingToProtect() {
        #expect(BriefingChange(current: [], next: entries(forYou: [1, 2])) == nil)
    }
}
