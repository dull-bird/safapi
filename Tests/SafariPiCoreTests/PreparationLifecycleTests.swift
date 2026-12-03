import Foundation
import Testing
@testable import SafariPiCore

struct PreparationLifecycleTests {
    @Test func acknowledgementDoesNotEndPreparationAndDeadlineIsFinite() {
        let now = Date(timeIntervalSince1970: 100)
        var state = PreparationLifecycle()
        let began = state.begin("first", now: now)
        #expect(began && state.phase == .running && state.nonce == "first")
        let concurrent = state.begin("second", now: now)
        let early = state.expire("first", now: now.addingTimeInterval(29))
        #expect(!concurrent && !early)
        let expired = state.expire("first", now: now.addingTimeInterval(30))
        #expect(expired && state.phase == .timedOut && state.nonce == nil)
        let late = state.finish("first", as: .ready)
        #expect(!late)
    }
    @Test func staleCompletionOrDeadlineCannotReplaceANewJob() {
        var state = PreparationLifecycle()
        let now = Date(timeIntervalSince1970: 100)
        let old = state.begin("old", now: now)
        let cancelled = state.finish("old", as: .cancelled)
        let new = state.begin("new", now: now)
        #expect(old && cancelled && new)
        let stale = state.finish("old", as: .failed)
        let staleDeadline = state.expire("old", now: now.addingTimeInterval(40))
        #expect(!stale && !staleDeadline && state.nonce == "new" && state.phase == .running)
        let finished = state.finish("new", as: .ready)
        #expect(finished && state.phase == .ready && state.nonce == nil)
    }
}
