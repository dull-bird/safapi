import Foundation
import SafariPiCore
import Testing
@testable import SafariPiApp

@MainActor private final class OriginFixture {
    var current: ConversationOrigin?
    init(_ value: ConversationOrigin) { current = value }
}
@MainActor private final class SuspendedAttachment {
    private var pending: CheckedContinuation<SafariContextAttachment, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    func read() async -> SafariContextAttachment {
        await withCheckedContinuation { pending = $0; waiter?.resume(); waiter = nil }
    }
    func started() async { if pending == nil { await withCheckedContinuation { waiter = $0 } } }
    func finish(_ attachment: SafariContextAttachment) { pending?.resume(returning: attachment); pending = nil }
}
@MainActor struct ScopedAttachmentCaptureTests {
    private var attachment: SafariContextAttachment { .tabMetadata(.init(id: "fixture", windowId: 1, tabIndex: 1, title: "Synthetic A", url: "https://example.com/a", isActive: true)) }
    @Test func lateACompletionCannotEnterBOrAnABAConversation() async throws {
        let a = ConversationOrigin(scope: "A", generation: UUID())
        for target in [ConversationOrigin(scope: "B", generation: UUID()), nil, ConversationOrigin(scope: "A", generation: UUID())] {
            let box = OriginFixture(a), pending = SuspendedAttachment(), ui = CompanionPresentation()
            let task = Task {
                if let value = try await ScopedAttachmentCapture.run(origin: a, current: { box.current }, operation: pending.read) { ui.stage(value) }
            }
            await pending.started(); box.current = target; pending.finish(attachment); try await task.value
            #expect(ui.stagedAttachments.isEmpty)
        }
    }
    @Test func unchangedScopeStagesAndPreexistingStaleScopeDoesNotRead() async throws {
        let a = ConversationOrigin(scope: "A", generation: UUID()), pending = SuspendedAttachment(), ui = CompanionPresentation()
        let box = OriginFixture(a)
        let task = Task { try await ScopedAttachmentCapture.run(origin: a, current: { box.current }, operation: pending.read) }
        await pending.started(); pending.finish(attachment)
        let accepted = try #require(try await task.value); ui.stage(accepted)
        #expect(ui.stagedAttachments == [attachment])
        box.current = nil
        var reads = 0
        let rejected = try await ScopedAttachmentCapture.run(origin: a, current: { box.current }) { reads += 1; return attachment }
        #expect(rejected == nil && reads == 0)
        ui.showsSettings = true; ui.openTabs()
        #expect(ui.showsTabs && !ui.showsSettings)
    }
    @Test func cancellingCaptureCannotStageItsLateResult() async throws {
        let a = ConversationOrigin(scope: "A", generation: UUID()), pending = SuspendedAttachment()
        let task = Task { try await ScopedAttachmentCapture.run(origin: a, current: { a }, operation: pending.read) }
        await pending.started(); task.cancel(); pending.finish(attachment)
        #expect(try await task.value == nil)
    }
}
