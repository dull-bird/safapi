import Foundation
import Testing
import SafariPiCore
@testable import SafariPiApp

@MainActor private final class NativeConversationFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let suite = "SafaPiNativeConversation." + UUID().uuidString
    let defaults: UserDefaults
    let archive: ConversationArchive
    let backend: PiRpcClient
    var commands: [[String: Any]] = []
    var promptReply: (@MainActor ([String: Any]) async throws -> PiRpcResponse)?
    var scopeReply: (@MainActor (String) async throws -> Void)?
    var controlReply: (@MainActor (String) async throws -> Void)?
    var omitScopeACK = false
    init() {
        defaults = UserDefaults(suiteName: suite)!
        archive = ConversationArchive(root: root)
        backend = PiRpcClient(preferences: CompanionPreferences(defaults: defaults), conversations: archive)
        backend.disableChildLaunch = true
        backend.seedFixtureNativeBinding()
        backend.fixtureCommandHandler = { [unowned self] data in
            let command = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            self.commands.append(command)
            let type = command["type"] as? String ?? ""
            let id = command["id"] as? String
            if ["clear_queue", "abort"].contains(type), let controlReply { try await controlReply(type) }
            if let message = command["message"] as? String, message.hasPrefix("/safapi-scope ") {
                let scope = String(message.dropFirst("/safapi-scope ".count).split(separator: " ")[0])
                if let scopeReply { try await scopeReply(scope) }
                if !omitScopeACK {
                    let ack = try JSONSerialization.data(withJSONObject: ["protocol": "safapi-scope/1", "id": scope, "ephemeral": true])
                    backend.receiveFixtureRecord(.extensionUIRequest(.init(id: "scope-ack", method: "notify", message: String(decoding: ack, as: UTF8.self))))
                }
            } else if type == "prompt", !(command["message"] as? String ?? "").hasPrefix("/"), let promptReply {
                return try await promptReply(command)
            }
            let result: [String: Any] = type == "get_state" ? ["isStreaming": false, "isCompacting": false, "pendingMessageCount": 0] : [:]
            return PiRpcResponse(id: id, command: type, success: true, error: nil, dataJSON: try JSONSerialization.data(withJSONObject: result))
        }
    }
    func beginA() {
        backend.seedFixtureTranscript { $0.appendLocalUserMessage(displayText: "Question A") }
        backend.receiveFixtureRecord(.agentStart)
        backend.receiveFixtureRecord(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: "Partial A"), usage: nil))
    }
    var mutationCommands: [String] {
        commands.compactMap { value in
            let type = value["type"] as? String ?? ""
            if type == "abort" || type == "clear_queue" { return type }
            if let message = value["message"] as? String, message.hasPrefix("/safapi-scope ") { return message }
            return nil
        }
    }
    func cleanup() {
        backend.stop()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor private final class NativeReplyGate {
    private var completion: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var begun = false
    func notifyStarted() { begun = true; waiting?.resume(); waiting = nil }
    func suspend() async { await withCheckedContinuation { completion = $0; notifyStarted() } }
    func started() async { if !begun { await withCheckedContinuation { waiting = $0 } } }
    func finish() { completion?.resume(); completion = nil }
}

@MainActor struct NonCancellingConversationTests {
    @Test func browsingAnotherConversationNeverAbortsOrRebindsTheRunningNativeConversation() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA()
        let b = UUID().uuidString
        f.backend.requestConversation(b)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.displayedConversationScope == b)
        #expect(f.backend.conversationScope == "standalone")
        #expect(f.backend.transcript.isStreaming)
        #expect(f.backend.displayedTranscript.entries.isEmpty)
        #expect(f.mutationCommands.isEmpty)
        f.backend.receiveFixtureRecord(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: " continued"), usage: nil))
        #expect(f.backend.transcript.entries.last?.plainText == "Partial A continued")
        #expect(f.backend.displayedTranscript.entries.isEmpty)
        #expect(f.backend.captureConversationOrigin() == nil)
        let sent = await f.backend.sendPrompt(userText: "Must not become A's follow-up", attachments: [], expectedScope: b)
        #expect(!sent)
    }

    @Test func returningToRunningConversationShowsLiveDeltasWithoutStalePreviewOrScopeCommand() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA()
        let original = f.backend.conversationGeneration
        f.backend.requestConversation(UUID().uuidString)
        f.backend.requestConversation("standalone")
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationGeneration != original) // Preparation ABA remains invalidated.
        #expect(f.backend.displayedConversationScope == "standalone")
        f.backend.receiveFixtureRecord(.messageUpdate(delta: .textDelta(contentIndex: 0, delta: " latest"), usage: nil))
        #expect(f.backend.displayedTranscript.entries.last?.plainText == "Partial A latest")
        #expect(f.backend.displayedTranscript.isStreaming)
        #expect(!f.backend.isSwitchingConversation)
        #expect(f.mutationCommands.isEmpty)
    }

    @Test func preflightPinsNativeBindingAndLateACKStillBelongsToAAfterViewTaskCancellation() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        let gate = NativeReplyGate()
        f.promptReply = { command in
            await gate.suspend()
            return .init(id: command["id"] as? String, command: "prompt", success: true, error: nil,
                dataJSON: Data(#"{"disposition":"started"}"#.utf8))
        }
        let origin = try #require(f.backend.captureConversationOrigin())
        let sending = Task { await f.backend.sendPrompt(userText: "Frozen A question", attachments: [], expectedScope: "standalone", expectedOrigin: origin) }
        await gate.started()
        let b = UUID().uuidString
        f.backend.requestConversation(b)
        #expect(f.backend.hasNativeConversationWork && f.mutationCommands.isEmpty)
        sending.cancel() // View cancellation cannot retract bytes already dispatched.
        gate.finish()
        #expect(await sending.value)
        #expect(f.backend.conversationScope == "standalone" && f.backend.hasNativeConversationWork)
        #expect(f.mutationCommands.isEmpty)
        f.backend.receiveFixtureRecord(.agentStart)
        f.backend.receiveFixtureRecord(.messageEnd(.init(role: "assistant", text: "Completed A", blocks: [.text("Completed A")], stopReason: "stop")))
        f.backend.receiveFixtureRecord(.agentSettled(aborted: false))
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == b && !f.backend.isSwitchingConversation)
        let saved = try f.archive.load(key: "standalone", ephemeral: true).transcript
        #expect(saved.entries.contains { $0.plainText == "Frozen A question" })
        #expect(saved.entries.contains { $0.plainText == "Completed A" })
        #expect(f.backend.displayedTranscript.entries.isEmpty)
        #expect(f.mutationCommands.count == 1 && f.mutationCommands[0].hasPrefix("/safapi-scope " + b))
    }

    @Test func onlyLatestBrowsingTargetBindsAfterTheOriginalRunSettles() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA()
        let b = UUID().uuidString, c = UUID().uuidString
        f.backend.requestConversation(b); f.backend.requestConversation(c)
        #expect(f.mutationCommands.isEmpty)
        f.backend.receiveFixtureRecord(.messageEnd(.init(role: "assistant", text: "Partial A completed", blocks: [.text("Partial A completed")], stopReason: "stop")))
        f.backend.receiveFixtureRecord(.agentSettled(aborted: false))
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == c)
        #expect(f.mutationCommands == ["/safapi-scope " + c])
        #expect(try f.archive.load(key: "standalone", ephemeral: true).transcript.entries.last?.plainText == "Partial A completed")
    }

    @Test func explicitStopFromAnotherViewTargetsOnlyTheRunningNativeConversation() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let b = UUID().uuidString
        f.backend.requestConversation(b)
        #expect(f.mutationCommands.isEmpty)
        await f.backend.abortCurrentRun()
        #expect(f.mutationCommands == ["clear_queue", "abort"])
        #expect(f.backend.displayedConversationScope == b)
        f.backend.receiveFixtureRecord(.agentSettled(aborted: true))
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == b && f.backend.displayedTranscript.entries.isEmpty)
        #expect(try f.archive.load(key: "standalone", ephemeral: true).transcript.entries.contains { $0.plainText.contains("Partial A") })
    }

    @Test func genuineTruncatedProviderStreamKeepsPartialAndErrorWithoutAutomaticReplay() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let b = UUID().uuidString; f.backend.requestConversation(b)
        let error = "OpenAI Responses stream ended before a terminal response event"
        f.backend.receiveFixtureRecord(.messageEnd(.init(role: "assistant", text: "Partial A", blocks: [.text("Partial A")], stopReason: "error", errorMessage: error)))
        f.backend.receiveFixtureRecord(.agentSettled(aborted: false))
        await f.backend.awaitFixtureScopeTask()
        let saved = try f.archive.load(key: "standalone", ephemeral: true).transcript
        #expect(saved.entries.contains { $0.plainText.contains("Partial A") && $0.stopReason == "error" && $0.errorMessage == error })
        #expect(!saved.entries.contains { $0.plainText.contains("返回后可继续") })
        #expect(!f.commands.contains { ($0["message"] as? String)?.hasPrefix("/safapi-scope ") == false && $0["type"] as? String == "prompt" && !($0["message"] as? String ?? "").hasPrefix("/") })
        #expect(f.backend.conversationScope == b)
    }

    @Test func backgroundBrowserRequestsAndLateRepliesCannotReadOrPublishIntoOtherView() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); var reads = 0
        let gate = NativeReplyGate()
        f.backend.onBridgeRequest = { _, _ in reads += 1; await gate.suspend(); return ["ok": true, "data": "must-not-escape"] }
        let reading = Task { @MainActor in
            let result = await f.backend.executeNativeHostOperation("current_tab", args: [:])
            return result["ok"] as? Bool == false && result["data"] == nil
        }
        await gate.started()
        f.backend.requestConversation(UUID().uuidString)
        gate.finish()
        #expect(await reading.value)
        let denied = await f.backend.executeNativeHostOperation("fill_field", args: [:])
        #expect(denied["ok"] as? Bool == false && reads == 1)
        f.backend.requestConversation("standalone")
        // Returning is browsing, not permission to read a potentially different document.
        let stillRevoked = await f.backend.executeNativeHostOperation("read_tab", args: [:])
        #expect(stillRevoked["ok"] as? Bool == false && reads == 1)
    }

    @Test func missingDispatchACKDoesNotPermitRebindOrAutomaticResend() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.promptReply = { _ in throw PiClientError.timeout("fixture-dispatch") }
        let sent = await f.backend.sendPrompt(userText: "Exactly once", attachments: [], expectedScope: "standalone")
        #expect(!sent)
        f.backend.requestConversation(UUID().uuidString)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == "standalone" && f.backend.hasNativeConversationWork)
        #expect(f.mutationCommands.isEmpty)
        #expect(f.commands.filter { $0["message"] as? String == "Exactly once" }.count == 1)
        #expect(f.backend.backgroundConversationStatus.contains("状态未确认"))
    }

    @Test func missingScopeACKRevokesAuthorityAndDoesNotReplayOnAnotherDisplaySelection() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.omitScopeACK = true
        f.backend.requestConversation(UUID().uuidString)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.captureConversationOrigin() == nil)
        f.backend.requestConversation("standalone")
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.captureConversationOrigin() == nil && f.mutationCommands.count == 1)
    }

    @Test func selectionDuringAnActualNativeReplacementStillRequiresFinalVerifiedACK() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        let gate = NativeReplyGate(), b = UUID().uuidString
        f.scopeReply = { scope in if scope == b { await gate.suspend() } }
        f.backend.requestConversation(b)
        await gate.started()
        f.backend.requestConversation("standalone")
        #expect(f.backend.captureConversationOrigin() == nil)
        gate.finish()
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == "standalone" && f.backend.captureConversationOrigin() != nil)
        #expect(f.mutationCommands == ["/safapi-scope " + b, "/safapi-scope standalone"])
    }

    @Test func stopLeaseHoldsNativeAThroughNaturalTerminalAndSuspendedClearACK() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let b = UUID().uuidString, gate = NativeReplyGate()
        f.backend.requestConversation(b)
        f.controlReply = { type in if type == "clear_queue" { await gate.suspend() } }
        let stopping = Task { await f.backend.abortCurrentRun() }
        await gate.started()
        f.backend.receiveFixtureRecord(.agentSettled(aborted: false))
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == "standalone")
        #expect(f.mutationCommands == ["clear_queue"])
        #expect(await f.backend.sendPrompt(userText: "B must wait for Stop completion", attachments: [], expectedScope: b) == false)
        gate.finish(); #expect(await stopping.value)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == b)
        #expect(f.mutationCommands == ["clear_queue", "abort", "/safapi-scope " + b])
    }

    @Test func deletingBackgroundNativeAPreservesSelectedBAndDoesNotRecreateA() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); f.backend.persistCurrentConversation()
        let b = UUID().uuidString, gate = NativeReplyGate()
        f.backend.requestConversation(b)
        f.controlReply = { type in if type == "abort" { await gate.suspend() } }
        let deletion = Task { await f.backend.deleteConversation(id: "standalone") }
        await gate.started()
        f.backend.receiveFixtureRecord(.agentSettled(aborted: true))
        await f.backend.awaitFixtureScopeTask()
        gate.finish(); #expect(await deletion.value)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.displayedConversationScope == b && f.backend.conversationScope == b)
        #expect(f.mutationCommands.filter { $0.hasPrefix("/safapi-scope ") } == ["/safapi-scope " + b])
        #expect(try f.archive.load(key: "standalone", ephemeral: true).transcript.entries.isEmpty)
    }

    @Test func stopClearACKFromOldBindingCannotSendAbortToRestartedBinding() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let gate = NativeReplyGate(), b = UUID().uuidString
        f.controlReply = { type in if type == "clear_queue" { await gate.suspend() } }
        let stopping = Task { await f.backend.abortCurrentRun() }
        await gate.started()
        f.backend.seedFixtureNativeBinding(scope: b) // Authoritative binding replacement/reset.
        f.backend.seedFixtureTranscript { $0.reset() }
        #expect(await f.backend.sendPrompt(userText: "New B after reset", attachments: [], expectedScope: b))
        gate.finish(); #expect(await stopping.value == false)
        #expect(f.mutationCommands == ["clear_queue"])
        #expect(f.backend.conversationScope == b && f.backend.hasNativeConversationWork)
        #expect(!f.backend.isStoppingNativeConversation)
    }

    @Test func oldAbortACKCannotCancelNewBindingsPendingDispatchOrMutateItsFlags() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let abortGate = NativeReplyGate(), promptGate = NativeReplyGate(), b = UUID().uuidString
        f.controlReply = { type in if type == "abort" { await abortGate.suspend() } }
        let stopping = Task { await f.backend.abortCurrentRun() }
        await abortGate.started()
        f.backend.seedFixtureNativeBinding(scope: b)
        f.backend.seedFixtureTranscript { $0.reset() }
        f.promptReply = { command in
            await promptGate.suspend()
            return .init(id: command["id"] as? String, command: "prompt", success: true, error: nil, dataJSON: Data(#"{"disposition":"started"}"#.utf8))
        }
        let sendingB = Task { await f.backend.sendPrompt(userText: "B's own dispatch", attachments: [], expectedScope: b) }
        await promptGate.started()
        abortGate.finish(); #expect(await stopping.value == false)
        promptGate.finish(); #expect(await sendingB.value)
        #expect(f.backend.conversationScope == b && f.backend.hasNativeConversationWork)
        #expect(f.backend.transcript.entries.last?.plainText == "B's own dispatch")
    }

    @Test func clickTimeStopTargetCannotCancelNewManualSubmissionOnSameBinding() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let oldTarget = try #require(f.backend.captureNativeStopTarget())
        f.backend.receiveFixtureRecord(.agentSettled(aborted: false))
        await f.backend.awaitFixtureScopeTask()
        #expect(await f.backend.sendPrompt(userText: "New A turn", attachments: [], expectedScope: "standalone"))
        await f.backend.abortCurrentRun(target: oldTarget)
        #expect(f.mutationCommands.isEmpty && f.backend.hasNativeConversationWork)
    }

    @Test func stopLeaseRejectsSameBindingSendsAndCoalescesDuplicateStopCommands() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let gate = NativeReplyGate()
        let target = try #require(f.backend.captureNativeStopTarget())
        f.controlReply = { type in if type == "clear_queue" { await gate.suspend() } }
        let first = Task { await f.backend.abortCurrentRun(target: target) }
        await gate.started()
        #expect(f.backend.isStoppingNativeConversation && f.backend.captureConversationOrigin() == nil)
        #expect(await f.backend.sendPrompt(userText: "Must not run during Stop", attachments: [], expectedScope: "standalone") == false)
        let joined = NativeReplyGate()
        f.backend.fixtureStopJoinHandler = { joined.notifyStarted() }
        let second = Task { await f.backend.abortCurrentRun(target: target) }
        await joined.started()
        gate.finish(); #expect(await first.value); #expect(await second.value)
        #expect(f.mutationCommands == ["clear_queue", "abort"])
        #expect(!f.backend.isStoppingNativeConversation)
    }

    @Test func failedQueueClearStillAttemptsOnlyTheOriginalAbortAndDoesNotClaimFullStop() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA()
        f.controlReply = { type in if type == "clear_queue" { throw PiClientError.timeout("fixture-clear") } }
        #expect(await f.backend.abortCurrentRun() == false)
        #expect(f.mutationCommands == ["clear_queue", "abort"])
        #expect(f.backend.transcript.entries.contains { $0.plainText.contains("排队问题清理未获得确认") })
    }

    @Test func failedStopCannotDeleteBackgroundNativeArchive() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); f.backend.persistCurrentConversation()
        let b = UUID().uuidString; f.backend.requestConversation(b)
        f.controlReply = { type in if type == "abort" { throw PiClientError.timeout("fixture-abort") } }
        #expect(await f.backend.deleteConversation(id: "standalone") == false)
        #expect(try !f.archive.load(key: "standalone", ephemeral: true).transcript.entries.isEmpty)
        #expect(f.backend.conversationScope == "standalone" && f.backend.displayedConversationScope == b)
        #expect(f.mutationCommands == ["clear_queue", "abort"])
    }

    @Test func selectingRetiringAWhileDeleteAwaitsCannotInventUncoordinatedReplacement() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); f.backend.persistCurrentConversation()
        let b = UUID().uuidString, gate = NativeReplyGate(), obsoleteReplacement = UUID().uuidString
        f.backend.requestConversation(b)
        f.controlReply = { type in if type == "abort" { await gate.suspend() } }
        let deleting = Task { await f.backend.deleteConversation(id: "standalone", replacementScope: obsoleteReplacement) }
        await gate.started()
        f.backend.requestConversation("standalone")
        f.backend.receiveFixtureRecord(.agentSettled(aborted: true))
        gate.finish(); #expect(await deleting.value)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.displayedConversationScope == "standalone" && f.backend.displayedTranscript.entries.isEmpty)
        #expect(f.backend.captureConversationOrigin() == nil)
        #expect(f.mutationCommands == ["clear_queue", "abort"])
        // Only the workspace caller selects the replacement; backend has not invented C.
        let c = UUID().uuidString; f.backend.requestConversation(c)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == c && f.backend.displayedConversationScope == c)
        #expect(f.mutationCommands.last == "/safapi-scope " + c)
    }

    @Test func historyDeleteFailedStopKeepsSelectedWorkspaceCompanionAndBackendTogether() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); f.backend.persistCurrentConversation()
        let workspace = TopicWorkspace(archive: f.archive, isEphemeral: { true })
        let registry = SafariTabRegistry()
        var companionScope = workspace.scopeID
        workspace.onChange = { scope in companionScope = scope; f.backend.requestConversation(scope) }
        f.controlReply = { type in if type == "abort" { throw PiClientError.timeout("history-stop") } }
        let deleted = await HistoryDeletionCoordinator.delete(id: "standalone", workspace: workspace, backend: f.backend,
            registry: { registry }, onReplacement: { companionScope = $0 })
        #expect(!deleted)
        #expect(workspace.scopeID == "standalone" && companionScope == workspace.scopeID)
        #expect(f.backend.displayedConversationScope == workspace.scopeID && f.backend.conversationScope == "standalone")
        #expect(try !f.archive.load(key: "standalone", ephemeral: true).transcript.entries.isEmpty)
        #expect(f.mutationCommands == ["clear_queue", "abort"])
    }

    @Test func historyDeleteFailedStopDoesNotOverwriteNewerWorkspaceSelection() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); f.backend.persistCurrentConversation()
        let workspace = TopicWorkspace(archive: f.archive, isEphemeral: { true }), registry = SafariTabRegistry()
        let gate = NativeReplyGate(), b = UUID().uuidString
        var companionScope = workspace.scopeID
        workspace.onChange = { scope in companionScope = scope; f.backend.requestConversation(scope) }
        f.controlReply = { type in
            if type == "abort" { await gate.suspend(); throw PiClientError.timeout("history-stop") }
        }
        let deletion = Task { await HistoryDeletionCoordinator.delete(id: "standalone", workspace: workspace,
            backend: f.backend, registry: { registry }, onReplacement: { companionScope = $0 }) }
        await gate.started()
        workspace.selectHistoricalConversation(b, registry: registry)
        gate.finish(); #expect(await deletion.value == false)
        #expect(workspace.scopeID == b && companionScope == b && f.backend.displayedConversationScope == b)
        #expect(f.backend.conversationScope == "standalone" && f.mutationCommands == ["clear_queue", "abort"])
        #expect(try !f.archive.load(key: "standalone", ephemeral: true).transcript.entries.isEmpty)
    }

    @Test func historyDeleteSuccessChoosesReplacementOnlyAfterCommitAndKeepsWorkspaceAligned() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); f.backend.persistCurrentConversation()
        let workspace = TopicWorkspace(archive: f.archive, isEphemeral: { true }), registry = SafariTabRegistry()
        let gate = NativeReplyGate()
        var companionScope = workspace.scopeID
        f.controlReply = { type in if type == "abort" { await gate.suspend() } }
        let deletion = Task { await HistoryDeletionCoordinator.delete(id: "standalone", workspace: workspace,
            backend: f.backend, registry: { registry }, onReplacement: { companionScope = $0 }) }
        await gate.started()
        #expect(workspace.scopeID == "standalone" && companionScope == "standalone")
        f.backend.receiveFixtureRecord(.agentSettled(aborted: true))
        gate.finish(); #expect(await deletion.value)
        await f.backend.awaitFixtureScopeTask()
        #expect(workspace.scopeID != "standalone" && f.backend.conversationScope == workspace.scopeID)
        #expect(f.backend.displayedConversationScope == workspace.scopeID && companionScope == workspace.scopeID)
        #expect(try f.archive.load(key: "standalone", ephemeral: true).transcript.entries.isEmpty)
    }

    @Test func localSubmissionIdentitySurvivesDisplayAndNativeRebindForDraftRecoveryDeduplication() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        let id = UUID().uuidString, b = UUID().uuidString
        #expect(!f.backend.hasLocallySubmittedPrompt(id))
        #expect(await f.backend.sendPrompt(userText: "A submitted", attachments: [], expectedScope: "standalone", localMessageID: id))
        f.backend.requestConversation(b)
        f.backend.receiveFixtureRecord(.agentSettled(aborted: false))
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == b && f.backend.hasLocallySubmittedPrompt(id))
    }

    @Test func deletingViewedBOrResettingItsEmptyViewDoesNotAbortNativeA() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        f.beginA(); let b = UUID().uuidString, c = UUID().uuidString
        f.backend.requestConversation(b)
        let deleted = await f.backend.deleteConversation(id: b, replacementScope: c)
        #expect(deleted)
        await f.backend.newSession()
        #expect(f.backend.conversationScope == "standalone" && f.backend.transcript.isStreaming)
        #expect(f.mutationCommands.isEmpty && f.backend.displayedConversationScope == c)
    }

    @Test func piRpcGracefullyHandlesForeignAcpBookmarkAndIntroOnlyArchivesWithoutSessionBindingError() async throws {
        let f = NativeConversationFixture(); defer { f.cleanup() }
        // 1. Archive saved under an ACP backend (.json bookmark) should switch cleanly under Pi (.piRpc)
        let foreignScope = UUID().uuidString
        let foreignBookmark = f.root.appendingPathComponent("acp-scope-\(foreignScope).json").path
        var foreignTranscript = PiChatTranscript()
        foreignTranscript.appendLocalUserMessage(displayText: "Asked under AGY")
        try f.archive.save(foreignTranscript, key: foreignScope, ephemeral: false, sessionFile: foreignBookmark, context: nil)

        // 2. Archive containing only a proactive intro (no user turns, no sessionFile)
        let introScope = UUID().uuidString
        var introTranscript = PiChatTranscript()
        introTranscript.apply(.messageEnd(.init(role: "assistant", text: "Page summary", blocks: [.text("Page summary")], stopReason: "stop")))
        try f.archive.save(introTranscript, key: introScope, ephemeral: false, sessionFile: nil, context: nil)

        // Use non-ephemeral mode on Pi backend for this check
        f.backend.ephemeralSession = false
        await f.backend.selectBackend(.pi)
        f.backend.seedFixtureNativeBinding()

        f.backend.requestConversation(foreignScope)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == foreignScope)
        #expect(f.backend.conversationError == nil)

        f.backend.requestConversation(introScope)
        await f.backend.awaitFixtureScopeTask()
        #expect(f.backend.conversationScope == introScope)
        #expect(f.backend.conversationError == nil)
    }
}
