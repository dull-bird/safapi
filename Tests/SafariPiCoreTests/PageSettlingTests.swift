import Foundation
import Testing
@testable import SafariPiCore
struct PageSettlingTests {
    @Test func localReadinessHasOnlyThreeDelayedChecksAndNeverRenewsOnPolling() {
        let t = Date(); var budget = PageSettlingBudget()
        let first = budget.wait(now: t); #expect(first && budget.delay(now: t) == 1)
        let second = budget.wait(now: t.addingTimeInterval(1)); #expect(second && budget.delay(now: t.addingTimeInterval(1)) == 2)
        let third = budget.wait(now: t.addingTimeInterval(3)); #expect(third && budget.delay(now: t.addingTimeInterval(3)) == 4)
        let exhausted = budget.wait(now: t.addingTimeInterval(7)); #expect(!exhausted && budget.nextCheck == nil)
        #expect(budget.delay(now: t.addingTimeInterval(100)) == nil)
    }
    @Test func longLoadingExpiresAndReadyClearsOnlyPendingNotUsedBudget() {
        let t = Date(); var budget = PageSettlingBudget()
        budget.wait(now: t); budget.clearPending()
        #expect(budget.checks == 1 && budget.nextCheck == nil)
        let expired = budget.wait(now: t.addingTimeInterval(16))
        #expect(!expired && budget.nextCheck == nil)
    }
}
