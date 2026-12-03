import Foundation
import SafariPiCore
import Testing
@testable import SafariPiApp

@MainActor private final class SuspendedPromptContext {
    var origin: ConversationOrigin?
    private var continuation: CheckedContinuation<String, Never>?
    private var waiter: CheckedContinuation<Void, Never>?
    init(origin: ConversationOrigin) { self.origin = origin }
    func read() async -> String {
        await withCheckedContinuation { continuation = $0; waiter?.resume(); waiter = nil }
    }
    func started() async {
        if continuation == nil { await withCheckedContinuation { waiter = $0 } }
    }
    func finish() { continuation?.resume(returning: "context"); continuation = nil }
}

@MainActor struct PendingPromptPresentationTests {
    private let origin = ConversationOrigin(scope: "A", generation: UUID())
    private var attachment: SafariContextAttachment {
        .tabMetadata(.init(id: "fixture", windowId: 1, tabIndex: 1, title: "Frozen page", url: "https://example.com/a", isActive: true))
    }

    @Test func previewIsVisibleWhileContextIsSuspendedWithoutMutatingNativeTranscript() async throws {
        var native = PiChatTranscript()
        native.appendNotice("Existing history")
        let before = native
        let pending = PendingPromptPresentation(origin: origin, text: "  question  ", attachments: [attachment])
        let context = SuspendedPromptContext(origin: origin)
        let task = Task { await pending.prepare(currentOrigin: { context.origin }, operation: context.read) }
        await context.started()
        let projected = pending.project(native, currentOrigin: origin)
        #expect(projected.entries.count == 2)
        #expect(projected.entries.last?.id == pending.id)
        #expect(projected.entries.last?.text == "question")
        #expect(projected.entries.last?.attachments == [attachment.summary])
        #expect(projected.entries.last?.isStreaming == false)
        #expect(native == before) // Includes pending echo counters; only the copy changed.
        #expect(!native.isStreaming)
        #expect(pending.stage.label == "正在整理页面信息…")
        context.finish()
        #expect(await task.value == "context")
    }

    @Test func acceptedLocalAppendReusesIDAndDoesNotProjectOrEchoADuplicate() {
        var native = PiChatTranscript()
        var pending = PendingPromptPresentation(origin: origin, text: "question", attachments: [attachment])
        let projectedID = pending.project(native, currentOrigin: origin).entries.last?.id
        pending.stage = .sending
        #expect(pending.stage.label == "正在发送…")
        // The sendPrompt localMessageID contract uses the same existing reducer operation.
        native.appendLocalUserMessage(displayText: pending.displayText, attachments: [attachment.summary], id: pending.id)
        #expect(native.entries.last?.id == projectedID)
        #expect(pending.project(native, currentOrigin: origin) == native)
        native.apply(.messageStart(PiWireMessage(role: "user", text: "composed context + question", blocks: [])))
        #expect(native.entries.count == 1)
        #expect(native.entries.first?.id == pending.id)
    }

    @Test func staleScopeGenerationAndABARejectProjectionAndLateContext() async {
        for target in [ConversationOrigin(scope: "B", generation: UUID()), nil,
                       ConversationOrigin(scope: "A", generation: UUID())] {
            let pending = PendingPromptPresentation(origin: origin, text: "question", attachments: [])
            let context = SuspendedPromptContext(origin: origin)
            let task = Task { await pending.prepare(currentOrigin: { context.origin }, operation: context.read) }
            await context.started()
            context.origin = target
            #expect(pending.project(PiChatTranscript(), currentOrigin: target).entries.isEmpty)
            context.finish()
            #expect(await task.value == nil)
        }
    }

    @Test func cancellationPreservesFrozenDraftAndCannotPublishLateResult() async {
        let draft = "keep this question"
        let attachments = [attachment]
        let pending = PendingPromptPresentation(origin: origin, text: draft, attachments: attachments)
        let context = SuspendedPromptContext(origin: origin)
        var published = false
        let task = Task {
            if await pending.prepare(currentOrigin: { context.origin }, operation: context.read) != nil { published = true }
        }
        await context.started()
        task.cancel()
        context.finish()
        await task.value
        #expect(!published)
        #expect(pending.text == draft && pending.attachments == attachments)
    }

    @Test func previewAndStaleSendNeverEnterBackendOrArchiveWithoutNativeACK() async throws {
        let origin = ConversationOrigin(scope: UUID().uuidString, generation: UUID())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let archive = ConversationArchive(root: folder)
        let preferences = CompanionPreferences(defaults: defaults)
        preferences.piEphemeralSession = true
        let backend = PiRpcClient(preferences: preferences, conversations: archive)
        backend.disableChildLaunch = true
        defer { backend.stop() }
        let before = backend.transcript
        let pending = PendingPromptPresentation(origin: origin, text: "not sent", attachments: [attachment])
        #expect(pending.project(backend.displayedTranscript, currentOrigin: origin).entries.count == 1)
        #expect(backend.transcript == before)
        #expect(!backend.beginManualPromptPreparation(id: pending.id, origin: origin))
        let sent = await backend.sendPrompt(userText: pending.text, attachments: pending.attachments,
                                            expectedScope: origin.scope, expectedOrigin: origin, localMessageID: pending.id)
        #expect(!sent && backend.childPID == nil)
        #expect(backend.transcript == before)
        #expect(backend.captureConversationOrigin() == nil)
        #expect(try archive.load(key: origin.scope, ephemeral: true).transcript.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func staleBeforePreparationDoesNotReadAndAttachmentOnlyPreviewMatchesSendFallback() async {
        let pending = PendingPromptPresentation(origin: origin, text: " \n ", attachments: [attachment])
        var reads = 0
        let result = await pending.prepare(currentOrigin: { nil }) { reads += 1; return "wrong context" }
        #expect(result == nil && reads == 0)
        #expect(pending.project(PiChatTranscript(), currentOrigin: origin).entries.first?.text == "请结合附带的 Safari 上下文进行梳理或解答。")
    }

    @Test func restoreDraftIfUnusedRestoresOnlyOnSameOriginWhenComposerIsEmpty() {
        let pending = PendingPromptPresentation(origin: origin, text: "original question", attachments: [attachment])
        var draft = ""
        var staged: [SafariContextAttachment] = []
        // Wrong origin must never restore.
        pending.restoreDraftIfUnused(draft: &draft, attachments: &staged, currentOrigin: ConversationOrigin(scope: "B", generation: UUID()))
        #expect(draft.isEmpty && staged.isEmpty)
        // New user input must never be overwritten.
        draft = "new message"
        pending.restoreDraftIfUnused(draft: &draft, attachments: &staged, currentOrigin: origin)
        #expect(draft == "new message" && staged.isEmpty)
        // Empty composer on matching origin restores frozen draft and attachments cleanly.
        draft = "   "
        pending.restoreDraftIfUnused(draft: &draft, attachments: &staged, currentOrigin: origin)
        #expect(draft == "original question" && staged == [attachment])
    }

    @Test func cancelledPreparationRecoversOnlyAsOriginalScopesDraftWithoutOverwritingNewTyping() {
        let pending = PendingPromptPresentation(origin: ConversationOrigin(scope: "A", generation: UUID()), text: "Unsent A", attachments: [])
        var draft = "New typing", staged: [SafariContextAttachment] = []
        pending.recoverUnsentDraft(scope: "B", alreadySubmitted: false, draft: &draft, attachments: &staged)
        #expect(draft == "New typing")
        pending.recoverUnsentDraft(scope: "A", alreadySubmitted: false, draft: &draft, attachments: &staged)
        #expect(draft == "Unsent A\n\nNew typing" && staged.isEmpty)
    }

    @Test func locallySubmittedPromptIsNeverRecoveredAsADuplicateUnsentDraft() {
        let pending = PendingPromptPresentation(origin: ConversationOrigin(scope: "A", generation: UUID()), text: "Already submitted", attachments: [])
        var draft = "", staged: [SafariContextAttachment] = []
        pending.recoverUnsentDraft(scope: "A", alreadySubmitted: true, draft: &draft, attachments: &staged)
        #expect(draft.isEmpty && staged.isEmpty)
    }
}
