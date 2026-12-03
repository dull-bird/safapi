import Foundation
import Testing
@testable import SafariPiCore

struct AnalysisTurnFenceTests {
    @Test func onlyAManualSubmissionCreatesATurnAndNewSessionOrStopInvalidatesIt() {
        var fence = AnalysisTurnFence()
        let a = ConversationOrigin(scope: "A", generation: UUID())
        #expect(!fence.accepts(a))
        let first = fence.begin(origin: a)
        #expect(fence.accepts(a, turnID: first))
        #expect(!fence.accepts(ConversationOrigin(scope: "B", generation: UUID()), turnID: first))
        #expect(!fence.accepts(ConversationOrigin(scope: "A", generation: UUID()), turnID: first))
        #expect(fence.id == first) // Merely inspecting/receiving tool-loop events never creates a turn.
        let second = fence.begin(origin: a)
        #expect(second != first && !fence.accepts(a, turnID: first))
        fence.invalidate()
        #expect(!fence.accepts(a, turnID: second))
    }
}
