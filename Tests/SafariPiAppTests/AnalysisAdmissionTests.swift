import Foundation
import SafariPiCore
import Testing

@MainActor private final class SuspendedAnalysisAdmission {
    var gate = AnalysisTurnFence()
    let origin = ConversationOrigin(scope: "A", generation: UUID())
    var continuation: CheckedContinuation<Void, Never>?
    var modelCalls = 0
    func run() async -> Bool {
        guard let stamp = gate.captureAdmission(nonce: "old-nonce", origin: origin) else { return false }
        await withCheckedContinuation { continuation = $0 }
        guard gate.admit(stamp, origin: origin) else { return false }
        modelCalls += 1; return true
    }
}
@MainActor struct AnalysisAdmissionTests {
    @Test func queuedSendRevokesSuspendedAdmissionWithoutGivingItTheNextBudget() async throws {
        let host = SuspendedAnalysisAdmission()
        host.gate.begin(origin: host.origin)
        let pending = Task { await host.run() }
        for _ in 0..<200 {
            if host.continuation != nil { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(host.continuation != nil)
        host.gate.invalidate() // Send B queued: no new active token before an actual started ACK.
        #expect(host.gate.id == nil)
        let duringQueue = host.gate.captureAdmission(nonce: "A-cannot-use-B", origin: host.origin)
        #expect(duringQueue == nil)
        host.gate.begin(origin: host.origin) // Even a later confirmed started idle turn cannot revive A.
        host.continuation?.resume()
        let admitted = await pending.value
        #expect(!admitted && host.modelCalls == 0)
    }
    @Test func disableRevokesPendingAdmissionsWithoutChangingTheReservedTurn() {
        var gate = AnalysisTurnFence()
        let origin = ConversationOrigin(scope: "A", generation: UUID())
        let turn = gate.begin(origin: origin)
        let stamp = gate.captureAdmission(nonce: "pending", origin: origin)!
        gate.revokeAdmissions()
        let admitted = gate.admit(stamp, origin: origin)
        #expect(!admitted && gate.id == turn && gate.pendingNonces.isEmpty)
    }
}
