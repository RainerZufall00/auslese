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
        #expect(BriefingChange.newlyShown(current: current, next: next) == 3)
    }

    @Test func movingUpFromMoreCountsAsNew() {
        let current = entries(forYou: [1], more: [2])
        let next = entries(forYou: [2, 1])
        #expect(BriefingChange.newlyShown(current: current, next: next) == 1)
    }

    @Test func removalsReorderingAndMoreAreNotNew() {
        let current = entries(top: [1, 2], forYou: [3, 4])
        let next = entries(top: [2], forYou: [4, 3], more: [9, 10])
        #expect(BriefingChange.newlyShown(current: current, next: next) == 0)
    }

    @Test func emptyBriefingHasNothingToProtect() {
        #expect(BriefingChange.newlyShown(current: [], next: entries(forYou: [1, 2])) == 0)
        #expect(BriefingChange.newlyShown(current: entries(more: [1]), next: entries(forYou: [1, 2])) == 0)
    }
}
