import Combine
import CryptoKit
import Darwin
import Foundation
import SafariPiCore

enum PiConnectionState: Equatable, Sendable {
    case stopped
    case starting
    case ready
    case error(String)

    var label: String {
        label(for: .zh)
    }

    func label(for language: ResolvedAppLanguage) -> String {
        if language == .en {
            switch self {
            case .stopped: return "Stopped"
            case .starting: return "Connecting…"
            case .ready: return "Connected"
            case .error: return "Error"
            }
        }
        switch self {
        case .stopped: return "未启动"
        case .starting: return "启动中…"
        case .ready: return "已就绪"
        case .error: return "异常"
        }
    }
}

enum PiClientError: Error, LocalizedError {
    case binaryNotFound
    case processNotRunning
    case timeout(String)
    case commandFailed(String)

    var errorDescription: String? {
        let lang = L10n.resolved()
        switch self {
        case .binaryNotFound:
            return L10n.t("未检测到 pi 可执行文件（请确认已安装 @earendil-works/pi-coding-agent）。", "pi executable not found (ensure @earendil-works/pi-coding-agent is installed).", lang)
        case .processNotRunning:
            return L10n.t("Pi 后台进程当前未运行。", "Pi background process is not running.", lang)
        case .timeout(let cmd):
            return L10n.t("等待 Pi 响应超时（\(cmd)）。", "Timed out waiting for Pi response (\(cmd)).", lang)
        case .commandFailed(let detail):
            return detail
        }
    }
}

/// Queue-synchronized child process transport for `pi --mode rpc` (JSONL over stdin/stdout).
final class PiProcessTransport: @unchecked Sendable {
    private let ioQueue = DispatchQueue(label: "com.dullbird.safari-pi.rpc-io")
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var splitter = JsonlLineSplitter()
    private var stderrPartial = Data()
    private var isStopping = false

    private let onLine: @Sendable (Data) -> Void
    private let onStderrLine: @Sendable (String) -> Void
    private let onExit: @Sendable (Int32) -> Void

    init(
        onLine: @escaping @Sendable (Data) -> Void,
        onStderrLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) {
        self.onLine = onLine
        self.onStderrLine = onStderrLine
        self.onExit = onExit
    }

    func start(
        binaryPath: String,
        workingDirectory: String,
        ephemeralSession: Bool,
        runtimeArguments: [String],
        runnerPath: String,
        sdkPath: String,
        extraEnvironment: [String: String] = [:]
    ) throws -> Int32 {
        try startProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["node", runnerPath, "--sdk", sdkPath] + runtimeArguments,
            workingDirectory: workingDirectory,
            environment: Self.enrichedEnvironment(forBinaryPath: binaryPath, extraEnvironment: extraEnvironment)
        )
    }

    func startNodeScript(
        binaryPath: String,
        workingDirectory: String,
        scriptPath: String,
        arguments: [String],
        extraEnvironment: [String: String] = [:]
    ) throws -> Int32 {
        try startProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["node", scriptPath] + arguments,
            workingDirectory: workingDirectory,
            environment: Self.enrichedEnvironment(forBinaryPath: binaryPath, extraEnvironment: extraEnvironment)
        )
    }

    private func startProcess(
        executableURL: URL,
        arguments: [String],
        workingDirectory: String,
        environment: [String: String]
    ) throws -> Int32 {
        try ioQueue.sync {
            if let existing = process, existing.isRunning {
                return existing.processIdentifier
            }

            isStopping = false
            splitter = JsonlLineSplitter()
            stderrPartial = Data()

            let proc = Process()
            proc.executableURL = executableURL
            proc.arguments = arguments

            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: workingDirectory, isDirectory: &isDir), isDir.boolValue {
                proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory)
            } else {
                proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            }

            proc.environment = environment

            let inPipe = Pipe()
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard let self else { return }
                self.ioQueue.async {
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        if let remaining = self.splitter.flushRemaining() {
                            self.onLine(remaining)
                        }
                        return
                    }
                    let lines = self.splitter.append(data)
                    for line in lines {
                        self.onLine(line)
                    }
                }
            }

            errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard let self else { return }
                self.ioQueue.async {
                    if data.isEmpty {
                        handle.readabilityHandler = nil
                        if !self.stderrPartial.isEmpty,
                           let text = String(data: self.stderrPartial, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty {
                            self.onStderrLine(text)
                        }
                        self.stderrPartial.removeAll()
                        return
                    }
                    self.stderrPartial.append(data)
                    while let nl = self.stderrPartial.firstIndex(of: 0x0A) {
                        let lineData = Data(self.stderrPartial[self.stderrPartial.startIndex..<nl])
                        let next = self.stderrPartial.index(after: nl)
                        self.stderrPartial = next < self.stderrPartial.endIndex
                            ? Data(self.stderrPartial[next...])
                            : Data()
                        if let lineStr = String(data: lineData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !lineStr.isEmpty {
                            self.onStderrLine(lineStr)
                        }
                    }
                }
            }

            proc.terminationHandler = { [weak self] finishedProc in
                guard let self else { return }
                let status = finishedProc.terminationStatus
                self.ioQueue.async {
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    let intentional = self.isStopping
                    self.process = nil
                    self.stdinPipe = nil
                    self.stdoutPipe = nil
                    self.stderrPipe = nil
                    if !intentional {
                        self.onExit(status)
                    }
                }
            }

            try proc.run()
            self.process = proc
            self.stdinPipe = inPipe
            self.stdoutPipe = outPipe
            self.stderrPipe = errPipe
            return proc.processIdentifier
        }
    }

    func send(_ data: Data) throws {
        try ioQueue.sync {
            guard let proc = process, proc.isRunning, let inPipe = stdinPipe else {
                throw PiClientError.processNotRunning
            }
            try inPipe.fileHandleForWriting.write(contentsOf: data)
        }
    }

    func stop() {
        var procToWait: Process?
        ioQueue.sync {
            isStopping = true
            stdoutPipe?.fileHandleForReading.readabilityHandler = nil
            stderrPipe?.fileHandleForReading.readabilityHandler = nil
            try? stdinPipe?.fileHandleForWriting.close()
            procToWait = process
        }

        guard let proc = procToWait else { return }
        if proc.isRunning {
            let deadline = Date().addingTimeInterval(0.6)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.03)
            }
            if proc.isRunning {
                proc.terminate()
                let killDeadline = Date().addingTimeInterval(0.3)
                while proc.isRunning && Date() < killDeadline { Thread.sleep(forTimeInterval: 0.02) }
                // Bound cleanup of our own child, including startup stuck in a
                // filesystem/permission wait. Never leave orphan Pi workers.
                if proc.isRunning { _ = Darwin.kill(proc.processIdentifier, SIGKILL) }
            }
        }

        ioQueue.sync {
            process = nil
            stdinPipe = nil
            stdoutPipe = nil
            stderrPipe = nil
        }
    }

    private static func enrichedEnvironment(forBinaryPath binaryPath: String, extraEnvironment: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let binaryDir = URL(fileURLWithPath: binaryPath).deletingLastPathComponent().path
        let preferredDirs = [
            binaryDir,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path
        ]
        let existingDirs = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)

        var merged: [String] = []
        var seen = Set<String>()
        for dir in preferredDirs + existingDirs where !dir.isEmpty && !seen.contains(dir) {
            seen.insert(dir)
            merged.append(dir)
        }
        env["PATH"] = merged.joined(separator: ":")
        for (key, value) in extraEnvironment where key != "PATH" {
            env[key] = value
        }
        return env
    }
}

struct TranslationBatchResult: Sendable {
    let translations: [String: String]
    let modelName: String?
}

@MainActor
final class PiRpcClient: ObservableObject {
    @Published private(set) var activeBackend: AgentBackendKind
    @Published private(set) var detectedBackends: [AgentBackendKind: String] = [:]
    @Published private(set) var detectedPiPath: String?
    @Published private(set) var connectionState: PiConnectionState = .stopped
    @Published private(set) var transcript = PiChatTranscript()
    @Published private(set) var sessionState: PiSessionState?
    @Published private(set) var availableModels: [PiModelInfo] = []
    @Published private(set) var availableThinkingLevels: [String] = ["off"]
    @Published private(set) var sessionStats: PiSessionStats?
    @Published private(set) var childPID: Int32?
    @Published private(set) var lastStderrLines: [String] = []
    @Published private(set) var pendingExtensionDialog: PiExtensionUIRequest?
    @Published private(set) var extensionStatusText: String?
    @Published private(set) var runtimeCapabilities: RuntimeCapabilities?
    @Published private(set) var a2uiStore = A2UISurfaceStore()
    @Published private(set) var conversationScope = "standalone"
    private struct ConversationPreview { let scope: String; let transcript: PiChatTranscript }
    @Published private var conversationPreview: ConversationPreview?
    var displayedConversationScope: String { conversationPreview?.scope ?? conversationScope }
    var displayedTranscript: PiChatTranscript {
        if let preview = conversationPreview, preview.scope != conversationScope || !nativeScopeBound || deletedScopes.contains(preview.scope) { return preview.transcript }
        return transcript
    }
    var isRunningConversationInBackground: Bool { displayedConversationScope != conversationScope && hasNativeConversationWork }
    var backgroundConversationStatus: String {
        let lang = preferences.resolvedLanguage
        return nativeIdleUnconfirmed
            ? L10n.t("上一页的回答状态未确认，可去看看或手动停止", "Previous reply status unconfirmed. Check or stop it.", lang)
            : L10n.t("上一页还在回答，等它完成或停止后就能在这里发消息", "Another page is still replying. Wait or stop it to send here.", lang)
    }
    var displayedExtensionDialog: PiExtensionUIRequest? { displayedConversationScope == conversationScope ? pendingExtensionDialog : nil }
    var displayedA2UISurfaces: [A2UISurface] { a2uiStore.surfaces(forScope: displayedConversationScope) }
    var mayChangeNativeConfiguration: Bool { !hasNativeConversationWork && !isSwitchingConversation }
    var maySwitchBackendOrRuntime: Bool { !hasNativeConversationWork }
    @Published private(set) var isSwitchingConversation = false
    @Published private(set) var conversationGeneration = UUID() {
        didSet { manualPromptPreparation = nil }
    }
    func captureConversationOrigin() -> ConversationOrigin? {
        guard nativeScopeBound, !isSwitchingConversation, !isStoppingNativeConversation, !deletedScopes.contains(conversationScope) else { return nil }
        return ConversationOrigin(scope: conversationScope, generation: conversationGeneration)
    }
    func acceptsConversationOrigin(_ origin: ConversationOrigin) -> Bool { captureConversationOrigin() == origin }
    @Published private(set) var conversationError: String?
    @Published private(set) var decisionStatus: DecisionStatus?
    @Published private(set) var decisionBusy = false
    @Published private(set) var decisionError: String?
    private var decisionSecret: (nonce: String, value: String)?
    @Published var deepAnalysisEnabled: Bool {
        didSet {
            preferences.deepAnalysisEnabled = deepAnalysisEnabled
            if !deepAnalysisEnabled { revokeAnalysisBindings() } // Synchronous UI/admission revoke, no budget reset.
            sendAnalysisControl(deepAnalysisEnabled ? "enable" : "disable")
        }
    }
    @Published private(set) var analysisStatus = ""
    @Published private(set) var analysisPhase = ""
    private var analysisTurn = AnalysisTurnFence()
    private var analysisBindings: [String: [String: Any]] = [:]
    private var analysisActiveNonce: String?
    private var manualSubmissionNonce = UUID()
    private var manualPromptPreparation: (id: String, origin: ConversationOrigin)?

    func beginManualPromptPreparation(id: String, origin: ConversationOrigin) -> Bool {
        guard acceptsConversationOrigin(origin) else { return false }
        manualPromptPreparation = (id, origin)
        cancelCompanionIntro(); cancelVideoChapters(); invalidateAnalysisTurn()
        return true
    }

    func endManualPromptPreparation(id: String) {
        guard manualPromptPreparation?.id == id else { return }
        manualPromptPreparation = nil
    }
    private var originalSearchResults: [String: [String: Any]] = [:]
    private var proactiveRequests: [String: [String: Any]] = [:]
    private var proactivePreparation = PreparationLifecycle()
    var proactiveNonce: String? { proactivePreparation.nonce }
    private var proactiveDeadlineTask: Task<Void, Never>?
    private var videoChaptersRequests: [String: [String: Any]] = [:]
    private var videoChaptersPreparation = PreparationLifecycle()
    var videoChaptersNonce: String? { videoChaptersPreparation.nonce }
    private var videoChaptersDeadlineTask: Task<Void, Never>?
    private var translationRequests: [String: [String: Any]] = [:]
    private var translationContinuations: [String: CheckedContinuation<TranslationBatchResult, Error>] = [:]
    private var translationDeadlineTasks: [String: Task<Void, Never>] = [:]
    var onPreparedVideoChapters: ((_ chapters: [[String: Any]], _ timelineSummary: String?, _ model: String?, _ documentID: String, _ scope: String) -> Void)?
    var onVideoChaptersFailed: ((_ scope: String, _ documentID: String, _ code: String) -> Void)?
    var onVideoChaptersReadinessChanged: (() -> Void)?
    var onProactiveStatus: ((String) -> Void)?
    var onProactiveReadinessChanged: (() -> Void)?
    var onProactivePageChanged: ((String) -> Bool)?
    var onProactiveCommitted: ((String) -> Void)?
    var onProactiveCancelled: ((_ scope: String, _ url: String) -> Void)?
    var onProactiveFailed: ((_ scope: String, _ url: String, _ code: String) -> Void)?
    var onPreparedVideoPrompts: (([String: Any], String) -> Void)?
    var onPreparedPageHighlights: ((String, [[String: String]], String) -> Void)?
    var onPreparedSuggestedActions: ((String, [[String: Any]], String) -> Void)?
    private var requestedScope = "standalone"
    private(set) var nativeScopeBound = false
    private var scopeTaskNonce = UUID()
    private var scopeAcknowledgement: String?
    private var scopeAcknowledgementFile: String?
    private var scopeAcknowledgementEphemeral: Bool?
    private var boundSessionFile: String?
    private var scopeTask: Task<Void, Never>?
    private struct NativeBindingStamp: Equatable {
        let process: UUID
        let binding: UUID
        let scope: String
    }
    private var nativeBindingGeneration = UUID()
    private var nativeReplacementUncertain = false
    private var nativeBrowserToolsRevoked = false
    private var nativeTerminalSequence: UInt64 = 0
    private var nativeManualDispatchEpoch: UInt64 = 0
    private var localManualPromptIDs: Set<String> = []
    private var localManualPromptOrder: [String] = []
    func hasLocallySubmittedPrompt(_ id: String) -> Bool { localManualPromptIDs.contains(id) }
    struct NativeRunStopTarget: Equatable, Sendable {
        fileprivate let process: UUID
        fileprivate let binding: UUID
        fileprivate let scope: String
        fileprivate let dispatchEpoch: UInt64
    }
    @Published private(set) var isStoppingNativeConversation = false
    private var nativeStopNonce = UUID()
    private var nativeStopTarget: NativeRunStopTarget?
    private var nativeStopWaiters: [CheckedContinuation<Bool, Never>] = []
    @Published private var nativeRetirementLeases: Set<UUID> = []
    func captureNativeStopTarget() -> NativeRunStopTarget? {
        guard let stamp = nativeBindingStamp() else { return nil }
        return NativeRunStopTarget(process: stamp.process, binding: stamp.binding, scope: stamp.scope, dispatchEpoch: nativeManualDispatchEpoch)
    }
    private func acceptsNativeStopTarget(_ target: NativeRunStopTarget) -> Bool { captureNativeStopTarget() == target }
    @Published private var pendingPromptDispatches: Set<String> = []
    private var cancelledPromptDispatches: Set<String> = []
    @Published private var nativeRunAwaitingTerminal = false
    @Published private var nativeIdleCheckPending = false
    @Published private var nativeIdleUnconfirmed = false
    private var nativeIdleTask: Task<Void, Never>?
    var hasNativeConversationWork: Bool {
        isStoppingNativeConversation || !nativeRetirementLeases.isEmpty || !pendingPromptDispatches.isEmpty || nativeRunAwaitingTerminal || nativeIdleCheckPending || nativeIdleUnconfirmed
            || transcript.isStreaming || sessionState?.isStreaming == true || sessionState?.isCompacting == true
            || (sessionState?.pendingMessageCount ?? 0) > 0
    }
    private func nativeBindingStamp() -> NativeBindingStamp? {
        guard nativeScopeBound else { return nil }
        return NativeBindingStamp(process: startTaskNonce, binding: nativeBindingGeneration, scope: conversationScope)
    }
    private func acceptsNativeBinding(_ stamp: NativeBindingStamp) -> Bool {
        nativeBindingStamp() == stamp && !deletedScopes.contains(stamp.scope)
    }
    private func reconcileRequestedConversationWhenIdle() {
        guard !hasNativeConversationWork, scopeTask == nil,
              !nativeScopeBound || requestedScope != conversationScope else { return }
        requestConversation(requestedScope)
    }
    private func verifyNativeIdleAndReconcile() {
        guard nativeIdleTask == nil, let stamp = nativeBindingStamp() else { return }
        nativeIdleCheckPending = true
        nativeIdleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let confirmed = await self.refreshStateOnly()
            guard !Task.isCancelled, self.nativeBindingStamp() == stamp else { return }
            self.nativeIdleTask = nil; self.nativeIdleCheckPending = false
            self.nativeIdleUnconfirmed = !confirmed
            if !confirmed {
                self.conversationError = L10n.t("无法确认上一会话的运行状态，未自动切换；可在设置中重启连接。", "Unable to confirm previous session state; auto-switch skipped. Restart backend in Settings.", self.preferences.resolvedLanguage)
                return
            }
            self.reconcileRequestedConversationWhenIdle()
        }
    }
    private func resetNativeWork() {
        nativeBindingGeneration = UUID(); nativeReplacementUncertain = false; nativeBrowserToolsRevoked = false
        pendingPromptDispatches.removeAll(); cancelledPromptDispatches.removeAll(); nativeRunAwaitingTerminal = false
        nativeIdleTask?.cancel(); nativeIdleTask = nil
        nativeIdleCheckPending = false; nativeIdleUnconfirmed = false
        nativeStopNonce = UUID(); nativeStopTarget = nil; isStoppingNativeConversation = false
        let waiters = nativeStopWaiters; nativeStopWaiters.removeAll()
        nativeRetirementLeases.removeAll()
        for waiter in waiters { waiter.resume(returning: false) }
    }
    let conversations: ConversationArchive
    private var deletedScopes: Set<String> = []
    var currentConversationContext: ((String) -> ConversationContextHint?)?
    private var runningEphemeralSession: Bool?
    var archiveIsEphemeral: Bool { runningEphemeralSession ?? ephemeralSession }
    var hasActiveUserConversation: Bool { transcript.entries.contains { $0.role == .user } }

    func shouldSuppressProactiveIntro(forURL pageURL: String?, allowReloadRefresh: Bool = false) -> Bool {
        guard let pageURL, !pageURL.isEmpty else { return hasActiveUserConversation }
        if allowReloadRefresh { return false }
        if transcript.hasPreparedIntro(forURL: pageURL) { return true }
        return transcript.entries.contains { entry in
            guard entry.role == .user else { return false }
            let urlAttachments = entry.attachments.filter { !$0.detail.isEmpty }
            if urlAttachments.isEmpty {
                return true
            }
            return urlAttachments.contains { CompanionPrivacy.sameDocumentURL($0.detail, pageURL) }
        }
    }

    func applyA2UIBridgeOperation(_ args: [String: Any], scope: String) -> [String: Any] {
        do {
            let summary = try a2uiStore.apply(rawPayload: args, scope: scope)
            return ["ok": true, "data": summary.toBridgeDictionary()]
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    func updateA2UIDataValue(surfaceId: String, path: String, value: A2UIValue) {
        a2uiStore.updateDataValue(scope: displayedConversationScope, surfaceId: surfaceId, path: path, value: value)
    }

    func dismissA2UISurface(surfaceId: String) {
        a2uiStore.dismiss(scope: displayedConversationScope, surfaceId: surfaceId)
    }
    @Published private(set) var capabilityError: String?

    @Published var workingDirectoryPath: String {
        didSet { preferences.piWorkingDirectoryPath = workingDirectoryPath }
    }
    @Published var ephemeralSession: Bool {
        didSet {
            preferences.piEphemeralSession = ephemeralSession
            if oldValue != ephemeralSession { stop(); transcript.reset(); a2uiStore.clearAll(); conversationPreview = nil }
        }
    }
    @Published var autoStartPi: Bool {
        didSet { preferences.autoStartPi = autoStartPi }
    }

    var onBridgeRequest: (@MainActor (_ operation: String, _ args: [String: Any]) async -> [String: Any])?
    var workspaceFolderForScope: ((String) -> String?)?
    private var hostConfirmContinuations: [String: CheckedContinuation<Bool, Never>] = [:]
    private var pendingWorkspaceSyncScope: String?

    var disableChildLaunch = false
    var fixtureCommandHandler: (@MainActor (Data) async throws -> PiRpcResponse)?
    var fixtureStopJoinHandler: (@MainActor () -> Void)?
    func seedFixtureNativeBinding(scope: String = "standalone", ephemeral: Bool = true) {
        guard disableChildLaunch else { return }
        scopeTaskNonce = UUID(); scopeTask?.cancel(); scopeTask = nil
        resetNativeWork()
        conversationScope = scope; requestedScope = scope; conversationPreview = nil
        nativeScopeBound = true; isSwitchingConversation = false; runningEphemeralSession = ephemeral
        connectionState = .ready
    }
    func receiveFixtureRecord(_ record: PiRpcRecord) {
        guard disableChildLaunch else { return }
        handleRecord(record)
    }
    func awaitFixtureScopeTask() async {
        guard disableChildLaunch else { return }
        await nativeIdleTask?.value
        await scopeTask?.value
    }
    func seedFixtureTranscript(_ configure: (inout PiChatTranscript) -> Void) {
        guard disableChildLaunch else { return }
        configure(&transcript)
    }
    private let preferences: CompanionPreferences
    let runtimeManager: AgentRuntimeManager
    var runtimePaths: BackendRuntimePaths { runtimeManager.runtimePaths }
    private var transport: PiProcessTransport?
    private var nextRequestSequence: Int = 0
    private var pendingRequests: [String: CheckedContinuation<PiRpcResponse, Error>] = [:]
    private var startTask: Task<Void, Error>?
    private var startTaskNonce = UUID()

    init(
        preferences: CompanionPreferences = CompanionPreferences(),
        conversations: ConversationArchive = ConversationArchive(),
        runtimePaths: BackendRuntimePaths = .default
    ) {
        self.conversations = conversations
        self.preferences = preferences
        self.runtimeManager = AgentRuntimeManager(runtimePaths: runtimePaths)
        let initialBackend = preferences.backendKind
        self.activeBackend = initialBackend
        self.workingDirectoryPath = preferences.piWorkingDirectoryPath
        self.ephemeralSession = preferences.piEphemeralSession
        self.autoStartPi = preferences.autoStartPi
        self.deepAnalysisEnabled = preferences.deepAnalysisEnabled
        let detected = Self.detectAllBackends(paths: runtimePaths, preferences: preferences)
        self.detectedBackends = detected
        self.detectedPiPath = detected[initialBackend]
        self.runtimeManager.onRuntimeChanged = { [weak self] in
            self?.refreshBackendDetection()
        }
    }

    nonisolated static func locatePiSDKPath(binary: String) -> String? {
        var directory = URL(fileURLWithPath: binary).resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<6 {
            for relative in ["dist/index.js", "libexec/lib/node_modules/@earendil-works/pi-coding-agent/dist/index.js", "node_modules/@earendil-works/pi-coding-agent/dist/index.js"] {
                let candidate = directory.appendingPathComponent(relative).path
                if FileManager.default.isReadableFile(atPath: candidate) { return candidate }
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }

    nonisolated static func resourcePath(_ name: String) -> String? {
        if let path = locateBridgeExtensionPath() {
            let candidate = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(name).path
            if FileManager.default.isReadableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    nonisolated static func locateBridgeExtensionPath() -> String? {
        if let bundlePath = Bundle.main.resourceURL?
            .appendingPathComponent("safari-pi-bridge.ts").path,
           FileManager.default.isReadableFile(atPath: bundlePath) {
            return bundlePath
        }
        let cwdCandidate = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/safari-pi-bridge.ts").path
        if FileManager.default.isReadableFile(atPath: cwdCandidate) {
            return cwdCandidate
        }
        if let execURL = Bundle.main.executableURL {
            var dir = execURL.deletingLastPathComponent()
            for _ in 0..<5 {
                let candidate = dir.appendingPathComponent("Resources/safari-pi-bridge.ts").path
                if FileManager.default.isReadableFile(atPath: candidate) {
                    return candidate
                }
                dir.deleteLastPathComponent()
            }
        }
        return nil
    }

    nonisolated static func locateExecutable(named name: String) -> String? {
        let homeLocal = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/\(name)").path
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            homeLocal
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(name)"
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    nonisolated static func locateBackendBinary(for kind: AgentBackendKind) -> String? {
        for executable in kind.preset.candidateExecutables {
            if let path = locateExecutable(named: executable) { return path }
        }
        return nil
    }

    nonisolated static func detectAllBackends() -> [AgentBackendKind: String] {
        var result: [AgentBackendKind: String] = [:]
        for kind in AgentBackendKind.allCases {
            if let path = locateBackendBinary(for: kind) { result[kind] = path }
        }
        return result
    }

    static func resolveBinaryPath(
        for kind: AgentBackendKind,
        paths: BackendRuntimePaths,
        preferences: CompanionPreferences
    ) -> String? {
        switch preferences.runtimeSource(for: kind) {
        case .system:
            return locateBackendBinary(for: kind)
        case .managed:
            return paths.managedBinaryPath(for: kind)
        case .custom:
            guard let custom = preferences.customBinaryPath(for: kind),
                  FileManager.default.isExecutableFile(atPath: custom) else {
                return nil
            }
            return custom
        }
    }

    static func detectAllBackends(paths: BackendRuntimePaths, preferences: CompanionPreferences) -> [AgentBackendKind: String] {
        var result: [AgentBackendKind: String] = [:]
        for kind in AgentBackendKind.allCases {
            if let path = resolveBinaryPath(for: kind, paths: paths, preferences: preferences) {
                result[kind] = path
            }
        }
        return result
    }

    func resolveBinaryPath(for kind: AgentBackendKind) -> String? {
        Self.resolveBinaryPath(for: kind, paths: runtimePaths, preferences: preferences)
    }

    func runtimeSource(for kind: AgentBackendKind) -> BackendRuntimeSource {
        preferences.runtimeSource(for: kind)
    }

    func customBinaryPath(for kind: AgentBackendKind) -> String? {
        preferences.customBinaryPath(for: kind)
    }

    func configIsolation(for kind: AgentBackendKind) -> BackendConfigIsolation {
        preferences.configIsolation(for: kind)
    }

    func refreshBackendDetection() {
        runtimeManager.refreshStatus()
        let detected = Self.detectAllBackends(paths: runtimePaths, preferences: preferences)
        detectedBackends = detected
        detectedPiPath = detected[activeBackend]
    }

    func setRuntimeSource(_ source: BackendRuntimeSource, for kind: AgentBackendKind) {
        guard maySwitchBackendOrRuntime else { return }
        if kind == activeBackend && source != preferences.runtimeSource(for: kind) {
            stop()
        }
        preferences.setRuntimeSource(source, for: kind)
        refreshBackendDetection()
    }

    func setCustomBinaryPath(_ path: String?, for kind: AgentBackendKind) {
        guard maySwitchBackendOrRuntime else { return }
        if kind == activeBackend {
            stop()
        }
        preferences.setCustomBinaryPath(path, for: kind)
        preferences.setRuntimeSource(.custom, for: kind)
        refreshBackendDetection()
    }

    func setConfigIsolation(_ isolation: BackendConfigIsolation, for kind: AgentBackendKind) {
        guard maySwitchBackendOrRuntime else { return }
        if kind == activeBackend && isolation != preferences.configIsolation(for: kind) {
            stop()
        }
        preferences.setConfigIsolation(isolation, for: kind)
    }

    nonisolated static func locatePiBinary() -> String? {
        locateExecutable(named: "pi")
    }

    var currentDisplayModelName: String {
        currentDisplayModelName(for: .zh)
    }

    func currentDisplayModelName(for language: ResolvedAppLanguage) -> String {
        guard let model = sessionState?.model else {
            return connectionState == .ready
                ? L10n.t("未选择模型", "Select Model", language)
                : L10n.t("启动 \(activeBackend.shortName)", "Start \(activeBackend.shortName)", language)
        }
        if model.provider == "unknown" && model.id == "unknown" {
            return L10n.t("未配置模型", "No Model", language)
        }
        return model.displayName
    }

    // MARK: - Lifecycle

    func startIfNeeded() async throws {
        try Task.checkCancellation()
        if disableChildLaunch {
            if fixtureCommandHandler != nil && connectionState == .ready { return }
            throw PiClientError.commandFailed("离线界面测试未启动后台进程")
        }
        if connectionState == .ready && transport != nil {
            return
        }
        if let existing = startTask {
            return try await existing.value
        }

        let taskNonce = UUID(); startTaskNonce = taskNonce
        let task = Task<Void, Error> { @MainActor [weak self] in
            guard let self else { return }
            guard self.startTaskNonce == taskNonce, !Task.isCancelled else { throw CancellationError() }
            defer { if self.startTaskNonce == taskNonce { self.startTask = nil } }
            self.runningEphemeralSession = self.ephemeralSession

            let backend = self.activeBackend
            let detected = Self.detectAllBackends(paths: self.runtimePaths, preferences: self.preferences)
            self.detectedBackends = detected
            let binaryPath = detected[backend]
            self.detectedPiPath = binaryPath
            guard let binaryPath else {
                let source = self.preferences.runtimeSource(for: backend)
                let lang = self.preferences.resolvedLanguage
                let message: String
                switch source {
                case .managed:
                    message = L10n.t("\(backend.displayName) 的 SafaPi 托管隔离版尚未安装，请在设置中点击安装，或切回系统 CLI。", "Managed runtime for \(backend.displayName) is not installed yet. Install it in Settings or switch to System CLI.", lang)
                case .custom:
                    message = L10n.t("\(backend.displayName) 的手动指定路径无效或不可执行，请在设置中重新选择。", "Custom binary path for \(backend.displayName) is invalid or not executable.", lang)
                case .system:
                    let installHint = backend.preset.managedInstall != nil
                        ? L10n.t("可在设置中切到“SafaPi 托管隔离安装”一键安装。", "You can switch to SafaPi Managed install in Settings.", lang)
                        : L10n.t("请先确认已安装并在 PATH 中。", "Verify it is installed and available on PATH.", lang)
                    message = L10n.t("未检测到 \(backend.displayName) 可执行文件（\(backend.preset.candidateExecutables.joined(separator: " / "))），\(installHint)", "\(backend.displayName) executable not found (\(backend.preset.candidateExecutables.joined(separator: " / "))). \(installHint)", lang)
                }
                self.connectionState = .error(message)
                throw PiClientError.commandFailed(message)
            }

            if case .error = self.connectionState {
                self.transport?.stop()
                self.transport = nil
            }

            self.connectionState = .starting
            self.sessionState = nil
            self.lastStderrLines.removeAll()

            let processTransport = PiProcessTransport(
                onLine: { [weak self] data in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.startTaskNonce == taskNonce else { return }
                        self.handleIncomingLine(data)
                    }
                },
                onStderrLine: { [weak self] line in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.startTaskNonce == taskNonce else { return }
                        self.appendStderrLine(line)
                    }
                },
                onExit: { [weak self] exitCode in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.startTaskNonce == taskNonce else { return }
                        self.handleUnexpectedExit(status: exitCode)
                    }
                }
            )

            do {
                switch backend.protocolType {
                case .piRpc:
                    try await self.launchPiBackend(processTransport: processTransport, binaryPath: binaryPath)
                case .acp:
                    try await self.launchAcpBackend(processTransport: processTransport, backend: backend, binaryPath: binaryPath)
                }
                self.connectionState = .ready
                self.onProactiveReadinessChanged?()
                self.onVideoChaptersReadinessChanged?()
                if backend.protocolType == .piRpc {
                    self.sendAnalysisControl(self.deepAnalysisEnabled ? "enable" : "disable")
                }
            } catch {
                processTransport.stop()
                if self.startTaskNonce == taskNonce {
                    self.transport = nil; self.childPID = nil
                    self.connectionState = .error(error.localizedDescription)
                }
                throw error
            }
        }

        self.startTask = task
        try await task.value
        guard startTaskNonce == taskNonce, !Task.isCancelled else { throw CancellationError() }
        if !nativeScopeBound { requestConversation(requestedScope) }
    }

    private func stageRuntimeFiles(_ namedPaths: [(name: String, sourcePath: String, data: Data)]) throws -> URL {
        var digestData = Data()
        for item in namedPaths { digestData.append(item.data) }
        let digest = SHA256.hash(data: digestData).map { String(format: "%02x", $0) }.joined()
        let runtime = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SafariPi/runtime/\(digest)")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for item in namedPaths {
            let dest = runtime.appendingPathComponent(item.name)
            try item.data.write(to: dest, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
        }
        return runtime
    }

    private func launchPiBackend(processTransport: PiProcessTransport, binaryPath: String) async throws {
        guard let bridgePath = Self.locateBridgeExtensionPath(),
              let profilePath = Self.resourcePath("safari-profile.json"),
              let promptPath = Self.resourcePath("safari-system-prompt.md"),
              let runnerSource = Self.resourcePath("safari-runtime.mjs"),
              let providerAdapter = Self.resourcePath("safari-hkrc-provider.ts"),
              let decisionSource = Self.resourcePath("safari-decision-provider.ts"),
              let learningSource = Self.resourcePath("safari-learning.mjs"),
              let learningIntentSource = Self.resourcePath("safari-video-learning.mjs"),
              let videoChaptersSource = Self.resourcePath("safari-video-chapters.mjs"),
              let translateSource = Self.resourcePath("safari-translate.mjs"),
              let sitePromptsSource = Self.resourcePath("safari-site-prompts.mjs"),
              let searchSource = Self.resourcePath("safari-public-search.mjs"),
              let originalSearchSource = Self.resourcePath("safari-original-search.mjs"),
              let analysisSource = Self.resourcePath("safari-analysis.mjs"),
              let sdkPath = Self.locatePiSDKPath(binary: binaryPath) else {
            throw PiClientError.commandFailed("缺少 Safari 专用 profile/提示词/bridge，请重新构建 App")
        }
        let bridgeData = try Data(contentsOf: URL(fileURLWithPath: bridgePath))
        let runnerData = try Data(contentsOf: URL(fileURLWithPath: runnerSource))
        let adapterData = try Data(contentsOf: URL(fileURLWithPath: providerAdapter))
        let decisionData = try Data(contentsOf: URL(fileURLWithPath: decisionSource))
        let learningData = try Data(contentsOf: URL(fileURLWithPath: learningSource))
        let learningIntentData = try Data(contentsOf: URL(fileURLWithPath: learningIntentSource))
        let videoChaptersData = try Data(contentsOf: URL(fileURLWithPath: videoChaptersSource))
        let translateData = try Data(contentsOf: URL(fileURLWithPath: translateSource))
        let sitePromptsData = try Data(contentsOf: URL(fileURLWithPath: sitePromptsSource))
        let searchData = try Data(contentsOf: URL(fileURLWithPath: searchSource))
        let originalSearchData = try Data(contentsOf: URL(fileURLWithPath: originalSearchSource))
        let analysisData = try Data(contentsOf: URL(fileURLWithPath: analysisSource))
        let isolation = self.preferences.configIsolation(for: .pi)
        if isolation == .isolated {
            _ = try self.runtimeManager.prepareIsolatedProfileDirectory(for: .pi)
        }
        let extraEnv = self.runtimePaths.environmentOverrides(for: .pi, isolation: isolation)
        let agentDirectory = (extraEnv["PI_CODING_AGENT_DIR"] ?? ProcessInfo.processInfo.environment["PI_CODING_AGENT_DIR"]).map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".pi/agent")
        let providerSource = agentDirectory.appendingPathComponent("extensions/openai-hkrc.ts")
        var providerData = Data()
        if FileManager.default.fileExists(atPath: providerSource.path) {
            providerData = try Data(contentsOf: providerSource.resolvingSymlinksInPath())
            let hash = SHA256.hash(data: providerData).map { String(format: "%02x", $0) }.joined()
            guard providerData.count == 9150, hash == "70002b47ec9f8fdb0454aed15bd8858009e24878139f0adb1fee89bf244e557b" else {
                throw PiClientError.commandFailed("本机 hkrc provider 源码不匹配已审核版本；不执行、不借用主账号")
            }
        }
        var files: [(name: String, sourcePath: String, data: Data)] = [
            ("safari-pi-bridge.ts", bridgePath, bridgeData),
            ("safari-runtime.mjs", runnerSource, runnerData),
            ("safari-public-search.mjs", searchSource, searchData),
            ("safari-analysis.mjs", analysisSource, analysisData),
            ("safari-original-search.mjs", originalSearchSource, originalSearchData),
            ("safari-learning.mjs", learningSource, learningData),
            ("safari-video-learning.mjs", learningIntentSource, learningIntentData),
            ("safari-video-chapters.mjs", videoChaptersSource, videoChaptersData),
            ("safari-translate.mjs", translateSource, translateData),
            ("safari-site-prompts.mjs", sitePromptsSource, sitePromptsData),
            ("safari-decision-provider.ts", decisionSource, decisionData)
        ]
        if !providerData.isEmpty {
            files.append(("provider-openai-hkrc.ts", providerSource.path, providerData))
            files.append(("safari-hkrc-provider.ts", providerAdapter, adapterData))
        }
        let runtime = try stageRuntimeFiles(files)
        if self.preferences.hasCorruptModelChoice(for: .pi) {
            throw PiClientError.commandFailed("SafaPi 的模型设置无法读取，请在模型菜单重新选择。")
        }
        let appModel = self.preferences.modelChoice(for: .pi)
        let stagedBridge = runtime.appendingPathComponent("safari-pi-bridge.ts")
        let runnerPath = runtime.appendingPathComponent("safari-runtime.mjs")
        let stagedDecision = runtime.appendingPathComponent("safari-decision-provider.ts")
        var providerArguments: [String] = (appModel?.runtimeArguments ?? []) + ["--decision-extension", stagedDecision.path]
        if !providerData.isEmpty {
            providerArguments += ["--provider-extension", runtime.appendingPathComponent("safari-hkrc-provider.ts").path]
        }
        let profile = try JSONDecoder().decode(SafariRuntimeProfile.self, from: Data(contentsOf: URL(fileURLWithPath: profilePath)))
        let rawPrompt = try String(contentsOfFile: promptPath, encoding: .utf8)
        let lang = self.preferences.resolvedLanguage
        let prompt = lang == .en
            ? rawPrompt + "\n\n## Response Language\nThe SafaPi interface language is currently set to English. Respond in clear, natural English by default unless the user explicitly writes in or requests another language. Keep all headings, tool summaries, draft confirmation checklists, and A2UI card labels in English."
            : rawPrompt
        let sessions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SafariPi/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let pid = try processTransport.start(
            binaryPath: binaryPath,
            workingDirectory: self.workingDirectoryPath,
            ephemeralSession: self.archiveIsEphemeral,
            runtimeArguments: profile.arguments(bridge: stagedBridge.path, prompt: prompt, sessionDirectory: sessions.path, ephemeral: self.archiveIsEphemeral) + providerArguments,
            runnerPath: runnerPath.path,
            sdkPath: sdkPath,
            extraEnvironment: extraEnv
        )
        self.transport = processTransport
        self.childPID = pid

        try await self.syncInitialSessionMetadata()
        if let appModel {
            guard self.sessionState?.model?.provider == appModel.provider,
                  self.sessionState?.model?.id == appModel.id,
                  self.sessionState?.thinkingLevel == appModel.thinkingLevel else {
                throw PiClientError.commandFailed(L10n.t("SafaPi 未能确认所选模型与思考档位；未静默切换。", "SafaPi could not confirm the selected model and thinking level.", lang))
            }
            self.preferences.setModelChoice(appModel, for: .pi)
        }
    }

    private func launchAcpBackend(processTransport: PiProcessTransport, backend: AgentBackendKind, binaryPath: String) async throws {
        let lang = self.preferences.resolvedLanguage
        guard let promptPath = Self.resourcePath("safari-system-prompt.md"),
              let acpRuntimeSource = Self.resourcePath("safari-acp-runtime.mjs"),
              let mcpServerSource = Self.resourcePath("safari-mcp-server.mjs"),
              let toolDefsSource = Self.resourcePath("safari-tool-defs.mjs"),
              let sitePromptsSource = Self.resourcePath("safari-site-prompts.mjs"),
              let learningIntentSource = Self.resourcePath("safari-video-learning.mjs"),
              let videoChaptersSource = Self.resourcePath("safari-video-chapters.mjs"),
              let translateSource = Self.resourcePath("safari-translate.mjs"),
              let searchSource = Self.resourcePath("safari-public-search.mjs"),
              let originalSearchSource = Self.resourcePath("safari-original-search.mjs") else {
            throw PiClientError.commandFailed(L10n.t("缺少 Safari ACP 运行时资源，请重新构建 App", "Missing Safari ACP runtime resources; rebuild the app", lang))
        }
        let resourcePairs: [(String, String)] = [
            ("safari-acp-runtime.mjs", acpRuntimeSource),
            ("safari-mcp-server.mjs", mcpServerSource),
            ("safari-tool-defs.mjs", toolDefsSource),
            ("safari-site-prompts.mjs", sitePromptsSource),
            ("safari-video-learning.mjs", learningIntentSource),
            ("safari-video-chapters.mjs", videoChaptersSource),
            ("safari-translate.mjs", translateSource),
            ("safari-public-search.mjs", searchSource),
            ("safari-original-search.mjs", originalSearchSource)
        ]
        let stagedInput = try resourcePairs.map { name, path in
            (name: name, sourcePath: path, data: try Data(contentsOf: URL(fileURLWithPath: path)))
        }
        let runtime = try stageRuntimeFiles(stagedInput)
        guard let appModel = self.preferences.modelChoice(for: backend) else {
            throw PiClientError.commandFailed(L10n.t("SafaPi 的模型设置无法读取，请在模型菜单重新选择。", "SafaPi model settings could not be read; pick a model from the menu.", lang))
        }
        let rawPrompt = try String(contentsOfFile: promptPath, encoding: .utf8)
        let prompt = lang == .en
            ? rawPrompt + "\n\n## Response Language\nThe SafaPi interface language is currently set to English. Respond in clear, natural English by default unless the user explicitly writes in or requests another language. Keep all headings, tool summaries, draft confirmation checklists, and A2UI card labels in English."
            : rawPrompt
        let acpArgsData = try JSONSerialization.data(withJSONObject: backend.preset.acpArguments)
        let acpArgsJSON = String(data: acpArgsData, encoding: .utf8) ?? "[]"
        let sessions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SafariPi/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stagedRunner = runtime.appendingPathComponent("safari-acp-runtime.mjs")
        let stagedMcp = runtime.appendingPathComponent("safari-mcp-server.mjs")
        var runtimeArgs = [
            "--acp-command", binaryPath,
            "--acp-args-json", acpArgsJSON,
            "--provider-id", appModel.provider,
            "--app-model", appModel.id,
            "--app-thinking", appModel.thinkingLevel,
            "--ui-language", lang.rawValue,
            "--system-prompt", prompt,
            "--session-dir", sessions.path,
            "--mcp-server", stagedMcp.path
        ]
        if self.archiveIsEphemeral {
            runtimeArgs.append("--no-session")
        }
        let isolation = self.preferences.configIsolation(for: backend)
        if isolation == .isolated {
            _ = try self.runtimeManager.prepareIsolatedProfileDirectory(for: backend)
        }
        let extraEnv = self.runtimePaths.environmentOverrides(for: backend, isolation: isolation)
        let pid = try processTransport.startNodeScript(
            binaryPath: binaryPath,
            workingDirectory: self.workingDirectoryPath,
            scriptPath: stagedRunner.path,
            arguments: runtimeArgs,
            extraEnvironment: extraEnv
        )
        self.transport = processTransport
        self.childPID = pid

        try await self.syncInitialSessionMetadata()
        guard let actualModel = self.sessionState?.model,
              actualModel.provider == appModel.provider,
              (appModel.id == "default" || actualModel.id == appModel.id) else {
            throw PiClientError.commandFailed("SafaPi 未能确认所选模型与思考档位；未静默切换。")
        }
        let actualThinking = self.sessionState?.thinkingLevel ?? appModel.thinkingLevel
        if self.availableThinkingLevels.contains(appModel.thinkingLevel), actualThinking != appModel.thinkingLevel {
            throw PiClientError.commandFailed("SafaPi 未能确认所选思考档位；未静默切换。")
        }
        self.preferences.setModelChoice(
            CompanionModelChoice(provider: actualModel.provider, id: actualModel.id, thinkingLevel: actualThinking),
            for: backend
        )
    }

    func stop() {
        resetNativeWork()
        conversationGeneration = UUID()
        if nativeScopeBound && !archiveIsEphemeral && !deletedScopes.contains(conversationScope) {
            do {
                try conversations.save(
                    transcript,
                    key: conversationScope,
                    ephemeral: false,
                    sessionFile: boundSessionFile,
                    context: currentConversationContext?(conversationScope)
                )
            } catch { transcript.appendNotice(L10n.t("聊天档案保存失败，原始会话仍保留。", "Failed to save chat archive; existing session kept.", self.preferences.resolvedLanguage), severity: .error) }
        }
        cancelCompanionIntro(); cancelVideoChapters(); cancelAllTranslationBatches(); proactiveRequests.removeAll(); videoChaptersRequests.removeAll(); invalidateAnalysisTurn(); originalSearchResults.removeAll()
        nativeScopeBound = false; boundSessionFile = nil; isSwitchingConversation = true
        conversations.clearTransient()
        if archiveIsEphemeral { conversationPreview = nil }
        scopeTaskNonce = UUID(); scopeTask?.cancel(); scopeTask = nil
        startTaskNonce = UUID(); startTask?.cancel()
        startTask = nil; runningEphemeralSession = nil

        let pending = pendingRequests
        pendingRequests.removeAll()
        for (_, continuation) in pending {
            continuation.resume(throwing: PiClientError.processNotRunning)
        }
        cancelPendingHostConfirmations()

        transport?.stop()
        transport = nil
        childPID = nil
        pendingExtensionDialog = nil
        extensionStatusText = nil
        runtimeCapabilities = nil
        decisionSecret = nil; decisionStatus = nil
        capabilityError = nil
        connectionState = .stopped
    }

    func restart() async {
        stop()
        do {
            try await startIfNeeded()
        } catch {
            transcript.appendNotice(L10n.t("重启 Pi 失败：\(error.localizedDescription)", "Restart failed: \(error.localizedDescription)", self.preferences.resolvedLanguage), severity: .error)
        }
    }

    func persistCurrentConversation(force: Bool = false) {
        guard nativeScopeBound, !deletedScopes.contains(conversationScope) else { return }
        guard force || ConversationArchive.hasSubstantiveMessages(transcript) else { return }
        try? conversations.save(
            transcript,
            key: conversationScope,
            ephemeral: archiveIsEphemeral,
            sessionFile: boundSessionFile,
            context: currentConversationContext?(conversationScope)
        )
    }

    @discardableResult
    func deleteConversation(id: String, replacementScope: String? = nil) async -> Bool {
        let affectsActive = (id == conversationScope || id == requestedScope || id == displayedConversationScope)
        let ephemeral = archiveIsEphemeral
        let selectionGeneration = conversationGeneration
        let needsStop = id == conversationScope && hasNativeConversationWork
        let retirement = UUID()
        if affectsActive { nativeRetirementLeases.insert(retirement) }
        defer { nativeRetirementLeases.remove(retirement); reconcileRequestedConversationWhenIdle() }
        let lang = self.preferences.resolvedLanguage
        if affectsActive {
            deletedScopes.insert(id)
            if needsStop {
                let target = captureNativeStopTarget()
                guard let target, await abortCurrentRun(target: target), !Task.isCancelled,
                      acceptsNativeStopTarget(target), archiveIsEphemeral == ephemeral else {
                    deletedScopes.remove(id)
                    conversationError = L10n.t("上一页还没完全停止，暂时没删除记录。", "Previous page is still stopping; conversation not deleted.", lang)
                    return false
                }
            }
            cancelCompanionIntro()
            cancelVideoChapters()
            invalidateAnalysisTurn()
        }
        do {
            try conversations.deleteConversation(key: id, ephemeral: ephemeral)
            a2uiStore.clear(scope: id)
        } catch {
            deletedScopes.remove(id)
            conversationError = L10n.t("删除会话失败：\(error.localizedDescription)", "Delete failed: \(error.localizedDescription)", lang)
            return false
        }
        if requestedScope == id || displayedConversationScope == id {
            if let next = replacementScope, next != id, selectionGeneration == conversationGeneration { requestConversation(next) }
            else {
                // Only the workspace/UI may choose a replacement; never invent an uncoordinated C.
                conversationPreview = ConversationPreview(scope: id, transcript: .init())
                isSwitchingConversation = true
                conversationError = L10n.t("此会话已删除，请选择其他会话或新建对话。", "Conversation deleted. Select another or start a new chat.", lang)
            }
        } else {
            // Deleting background native A must not replace the user's selected B.
            reconcileRequestedConversationWhenIdle()
        }
        return true
    }

    var onConversationActivated: (() -> Void)?
    func requestConversation(_ scope: String) {
        let lang = self.preferences.resolvedLanguage
        if scope != conversationScope {
            if hasNativeConversationWork { nativeBrowserToolsRevoked = true }
            cancelCompanionIntro(); cancelVideoChapters(); invalidateAnalysisTurn()
        }
        requestedScope = scope
        conversationError = nil
        guard scope != conversationScope || isSwitchingConversation || !nativeScopeBound || deletedScopes.contains(scope) else { return }
        conversationGeneration = UUID(); isSwitchingConversation = true
        if deletedScopes.contains(scope) {
            conversationPreview = ConversationPreview(scope: scope, transcript: .init())
            conversationError = L10n.t("此会话已删除，请选择其他会话或新建对话。", "Conversation deleted. Select another or start a new chat.", lang)
            return
        }
        // Visible history/draft switches before any process startup, abort, page read or scope ACK.
        // `transcript` and `conversationScope` remain the old native binding until the verified ACK.
        do {
            let visible = scope == conversationScope && nativeScopeBound ? transcript : try conversations.load(key: scope, ephemeral: archiveIsEphemeral).transcript
            conversationPreview = ConversationPreview(scope: scope, transcript: visible)
        } catch {
            var unavailable = PiChatTranscript()
            unavailable.appendNotice(L10n.t("这份历史暂时无法读取，未用空会话替换原档案。", "Unable to load this conversation; existing archive kept.", lang), severity: .error)
            conversationPreview = ConversationPreview(scope: scope, transcript: unavailable)
        }
        guard !nativeReplacementUncertain else {
            conversationError = L10n.t("运行时会话绑定未确认，未继续发送；请在设置中重启连接。", "Session binding unconfirmed; restart connection in Settings.", lang)
            return
        }
        if nativeScopeBound && scope == conversationScope && scopeTask == nil {
            conversationPreview = nil; isSwitchingConversation = false
            onConversationActivated?()
            return
        }
        // Browsing another conversation is not cancellation. Keep the single native
        // binding until its authorized run/preflight has actually settled.
        guard !hasNativeConversationWork, scopeTask == nil else { return }
        let nonce = UUID(); scopeTaskNonce = nonce
        scopeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.scopeTaskNonce == nonce { self.scopeTask = nil } }
            var replacementDispatched = false
            do {
                try await self.startIfNeeded()
                while !self.nativeScopeBound || self.requestedScope != self.conversationScope {
                    try Task.checkCancellation()
                    guard !self.hasNativeConversationWork else { return }
                    let target = self.requestedScope
                    let previousScope = self.conversationScope, previousFile = self.boundSessionFile
                    let previousBound = self.nativeScopeBound, ephemeral = self.archiveIsEphemeral
                    let previousWasDeleted = self.deletedScopes.contains(previousScope)
                    let previousContext = self.currentConversationContext?(previousScope)
                    if previousBound && !previousWasDeleted {
                        try self.conversations.save(self.transcript, key: previousScope, ephemeral: ephemeral, sessionFile: previousFile, context: previousContext)
                    }
                    let restored = try self.conversations.load(key: target, ephemeral: ephemeral)
                    let id = self.nextRequestID(); self.scopeAcknowledgement = nil; self.scopeAcknowledgementFile = nil; self.scopeAcknowledgementEphemeral = nil
                    let isCompatibleBookmark: (String) -> Bool = { path in
                        switch self.activeBackend.preset.protocolType {
                        case .piRpc: return path.hasSuffix(".jsonl")
                        case .acp: return path.hasSuffix(".json")
                        }
                    }
                    let rawExistingFile = restored.sessionFile.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
                    let existingFile = rawExistingFile.flatMap { isCompatibleBookmark($0) ? $0 : nil }
                    let isCrossBackendBookmark = restored.sessionFile.map { !isCompatibleBookmark($0) } ?? false
                    let hasUserTurns = restored.transcript.entries.contains { $0.role == .user }
                    if !ephemeral && !isCrossBackendBookmark && existingFile == nil && hasUserTurns,
                       let expectedPath = restored.sessionFile, isCompatibleBookmark(expectedPath) {
                        throw PiClientError.commandFailed("历史会话文件已丢失，未切换到空会话")
                    }
                    let bookmark = existingFile.map { " " + Data($0.utf8).base64EncodedString() } ?? ""
                    let wsPath = self.workspaceFolderForScope?(target)
                    let wsToken = wsPath.map { " " + Data($0.utf8).base64EncodedString() } ?? ""
                    let scopeArgs = target + (wsToken.isEmpty ? bookmark : (bookmark.isEmpty ? " -" : bookmark) + wsToken)
                    replacementDispatched = true
                    let response = try await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-scope " + scopeArgs))
                    try Task.checkCancellation()
                    guard response.success, self.scopeAcknowledgement == target, self.scopeAcknowledgementEphemeral == ephemeral else { throw PiClientError.commandFailed("会话切换未获得运行时确认，已停止发送") }
                    if previousBound && !previousWasDeleted && !self.deletedScopes.contains(previousScope) {
                        try self.conversations.save(self.transcript, key: previousScope, ephemeral: ephemeral, sessionFile: previousFile, context: previousContext)
                    }
                    if previousWasDeleted { self.deletedScopes.remove(previousScope) }
                    let latestArchive = try self.conversations.load(key: target, ephemeral: ephemeral)
                    self.nativeBindingGeneration = UUID(); replacementDispatched = false
                    self.conversationScope = target; self.transcript = latestArchive.transcript
                    self.boundSessionFile = self.scopeAcknowledgementFile; self.nativeScopeBound = true
                    self.pendingExtensionDialog = nil
                    try await self.syncInitialSessionMetadata()
                }
                self.conversationPreview = nil
                self.isSwitchingConversation = false; self.conversationError = nil
                self.onConversationActivated?()
                self.flushPendingWorkspaceSyncIfIdle()
            } catch {
                if !Task.isCancelled {
                    if replacementDispatched {
                        self.nativeScopeBound = false; self.nativeBindingGeneration = UUID(); self.nativeReplacementUncertain = true
                    }
                    self.conversationError = L10n.t("暂时无法确认会话绑定，请在设置中重启连接。", "Unable to confirm session binding; restart connection in Settings.", self.preferences.resolvedLanguage)
                }
            }
        }
    }

    private func sendAnalysisControl(_ action: String) {
        guard transport != nil else { return }
        let processNonce = startTaskNonce
        Task { @MainActor [weak self] in
            guard let self, self.startTaskNonce == processNonce else { return }
            let id = self.nextRequestID()
            _ = try? await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-analysis " + action))
        }
    }
    private func revokeAnalysisBindings() {
        let nonces = Set(analysisTurn.pendingNonces + Array(analysisBindings.keys) + [analysisActiveNonce].compactMap { $0 })
        for nonce in nonces { sendAnalysisControl("cancel " + nonce) }
        analysisTurn.revokeAdmissions(); analysisBindings.removeAll(); analysisActiveNonce = nil
        analysisStatus = ""; analysisPhase = ""
    }
    private func invalidateAnalysisTurn() { revokeAnalysisBindings(); analysisTurn.invalidate(); manualSubmissionNonce = UUID() }
    func beginAnalysisAdmission(nonce: String) -> AnalysisTurnFence.Admission? {
        guard deepAnalysisEnabled, UUID(uuidString: nonce) != nil, !isSwitchingConversation else { return nil }
        return analysisTurn.captureAdmission(nonce: nonce, origin: captureConversationOrigin())
    }
    func discardAnalysisAdmission(nonce: String) { analysisTurn.discardAdmission(nonce: nonce) }
    func admitAnalysis(stamp: AnalysisTurnFence.Admission, source: [String: Any]) -> [String: Any]? {
        guard deepAnalysisEnabled, !isSwitchingConversation, analysisBindings.count < 4,
              analysisTurn.admit(stamp, origin: captureConversationOrigin()) else { return nil }
        let nonce = stamp.nonce, turn = stamp.turnID
        let data: [String: Any] = ["enabled": true, "scope": conversationScope, "turnID": turn, "documentId": source["documentId"] ?? NSNull()]
        analysisBindings[nonce] = data.merging(["source": source]) { old, _ in old }
        return data
    }
    func boundAnalysis(nonce: String, scope: String, turnID: String) -> [String: Any]? {
        guard deepAnalysisEnabled, scope == conversationScope, analysisTurn.accepts(captureConversationOrigin(), turnID: turnID),
              let binding = analysisBindings[nonce], binding["turnID"] as? String == turnID else { return nil }
        return binding["source"] as? [String: Any]
    }
    private func receiveAnalysisStatus(_ result: [String: Any]) {
        guard deepAnalysisEnabled, let nonce = result["nonce"] as? String, let scope = result["scope"] as? String,
              let turnID = result["turnID"] as? String, analysisBindings[nonce] != nil,
              scope == conversationScope, analysisTurn.accepts(captureConversationOrigin(), turnID: turnID),
              result["provider"] as? String == "openai-hkrc", result["model"] as? String == "gpt-6.2-sol",
              let phase = result["status"] as? String,
              ["running", "ready", "failed", "cancelled", "timed_out", "unavailable", "budget_exhausted"].contains(phase) else { return }
        let lang = self.preferences.resolvedLanguage
        analysisPhase = phase
        if phase == "running" {
            analysisActiveNonce = nonce; analysisStatus = L10n.t("独立分析：GPT-6.2 Sol（high）", "Deep analysis: GPT-6.2 Sol (high)", lang)
        } else {
            analysisBindings.removeValue(forKey: nonce)
            if analysisActiveNonce == nonce { analysisActiveNonce = nil }
            let usage = (result["tokens"] as? NSNumber).flatMap { $0.doubleValue.isFinite && $0.doubleValue >= 0 ? "\($0.intValue) tokens" : nil } ?? L10n.t("用量未返回", "tokens unknown", lang)
            let label: String = switch phase {
            case "ready": L10n.t("已完成", "Complete", lang)
            case "cancelled": L10n.t("已取消", "Cancelled", lang)
            case "timed_out": L10n.t("已超时，本次不重试", "Timed out", lang)
            case "unavailable": L10n.t("模型不可用，未切换其他模型", "Model unavailable", lang)
            case "budget_exhausted": L10n.t("本轮次数已用完", "Turn budget exhausted", lang)
            default: L10n.t("本次未完成", "Incomplete", lang)
            }
            analysisStatus = L10n.t("独立深度分析：" + label + "，" + usage, "Deep analysis: \(label) (\(usage))", lang)
        }
    }

    func searchOriginalVideo(title: String) async throws -> [String] {
        guard connectionState == .ready, let origin = captureConversationOrigin(), originalSearchResults.isEmpty else {
            throw PiClientError.commandFailed("公开查找连接未就绪")
        }
        let nonce = UUID().uuidString, processNonce = startTaskNonce
        originalSearchResults[nonce] = ["scope": origin.scope]
        defer { originalSearchResults.removeValue(forKey: nonce) }
        let bytes = try JSONSerialization.data(withJSONObject: ["nonce": nonce, "title": String(title.prefix(160))])
        return try await withTaskCancellationHandler {
            let id = nextRequestID()
            let reply = try await sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-original-search " + String(decoding: bytes, as: UTF8.self)), timeoutSeconds: 25)
            try Task.checkCancellation()
            guard reply.success, acceptsConversationOrigin(origin), let result = originalSearchResults[nonce],
                  result["scope"] as? String == origin.scope, result["status"] as? String == "ok",
                  let urls = result["urls"] as? [String] else { throw PiClientError.commandFailed("本次公开查找未完成") }
            return Array(urls.prefix(5))
        } onCancel: { [weak self] in
            Task { @MainActor in
                guard let self, self.startTaskNonce == processNonce else { return }
                let id = self.nextRequestID()
                _ = try? await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-original-search cancel " + nonce))
            }
        }
    }

    func isIssuedProactiveRequest(_ nonce: String, scope: String) -> Bool { proactiveRequests[nonce]?["scope"] as? String == scope && proactiveNonce == nonce }
    func bindProactiveContext(_ context: [String: Any], nonce: String) {
        guard let issued = proactiveRequests[nonce] else { return }
        proactiveRequests[nonce] = context.merging(issued) { _, issued in issued }
    }
    func frozenProactiveContext(_ nonce: String) -> [String: Any]? { proactiveRequests[nonce] }
    func proactiveWaitReason(scope: String) -> String? {
        let lang = preferences.resolvedLanguage
        if connectionState != .ready { return L10n.t("正在连接模型…", "Connecting backend…", lang) }
        if !nativeScopeBound || isSwitchingConversation || conversationScope != scope { return L10n.t("正在同步本页对话…", "Syncing this page's chat…", lang) }
        if manualPromptPreparation != nil { return L10n.t("正在发送…", "Sending…", lang) }
        if transcript.isStreaming { return L10n.t("等待当前回答完成…", "Waiting for current reply…", lang) }
        if proactiveNonce != nil { return L10n.t("正在生成页面摘要…", "Generating summary…", lang) }
        return nil
    }
    func prepareCompanionIntro(scope: String, pageURL: String? = nil, allowReloadRefresh: Bool = false) async {
        let lang = preferences.resolvedLanguage
        let suppressed = shouldSuppressProactiveIntro(forURL: pageURL, allowReloadRefresh: allowReloadRefresh)
        guard connectionState == .ready, nativeScopeBound, !isSwitchingConversation, conversationScope == scope,
              !suppressed,
              manualPromptPreparation == nil, !transcript.isStreaming, proactiveNonce == nil, proactiveRequests.count < 64 else {
            onProactiveStatus?(suppressed ? "" : (proactiveWaitReason(scope: scope) ?? ""))
            return
        }
        let nonce = UUID().uuidString
        guard proactivePreparation.begin(nonce) else { return }
        proactiveRequests[nonce] = ["scope": scope, "_hostGeneration": conversationGeneration.uuidString,
                                    "_hostSessionFile": boundSessionFile ?? "", "_hostEphemeral": archiveIsEphemeral,
                                    "_isReloadRefresh": allowReloadRefresh]
        onProactiveStatus?(allowReloadRefresh
            ? L10n.t("检测到页面刷新，正在重新整理导读…", "Page refreshed; updating overview…", lang)
            : L10n.t("正在生成页面导读…", "Preparing page overview…", lang))
        proactiveDeadlineTask?.cancel()
        proactiveDeadlineTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(65)) } catch { return }
            guard let self else { return }
            let frozen = self.proactiveRequests[nonce]
            guard self.proactivePreparation.expire(nonce) else { return }
            self.onProactiveStatus?(L10n.t("导读生成超时，点“重新读取”重试或直接提问。", "Overview timed out; click Retry or ask directly.", lang))
            self.onProactiveFailed?(
                (frozen?["scope"] as? String) ?? scope,
                (frozen?["url"] as? String) ?? (pageURL ?? ""),
                "timeout"
            )
            self.sendIntroCancellation(nonce: nonce)
        }
        do {
            let id = nextRequestID()
            let response = try await sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-intro prepare " + nonce), timeoutSeconds: 55)
            if !response.success {
                finishIntro(nonce, as: .failed, message: L10n.t("导读未启动，可直接提问。", "Overview did not start; ask directly.", lang))
                onProactiveFailed?(scope, pageURL ?? "", "start_failed")
            }
            // A command ACK is not a completed preparation. Await the terminal notification/deadline.
        } catch {
            finishIntro(nonce, as: .failed, message: L10n.t("导读请求中断，可直接提问。", "Overview interrupted; ask directly.", lang))
            onProactiveFailed?(scope, pageURL ?? "", "request_error")
            sendIntroCancellation(nonce: nonce)
        }
    }
    func cancelCompanionIntro() {
        guard let nonce = proactiveNonce else { return }
        let frozen = proactiveRequests[nonce]
        finishIntro(nonce, as: .cancelled, message: "")
        if let scope = frozen?["scope"] as? String, let url = frozen?["url"] as? String {
            onProactiveCancelled?(scope, url)
        }
        sendIntroCancellation(nonce: nonce)
    }
    private func finishIntro(_ nonce: String, as phase: PreparationLifecycle.Phase, message: String) {
        guard proactivePreparation.finish(nonce, as: phase) else { return }
        proactiveDeadlineTask?.cancel(); proactiveDeadlineTask = nil
        onProactiveStatus?(message)
    }
    private func sendIntroCancellation(nonce: String) {
        guard transport != nil else { return }
        let generation = startTaskNonce
        Task { @MainActor [weak self] in
            guard let self, self.startTaskNonce == generation else { return }
            let id = self.nextRequestID()
            _ = try? await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-intro cancel " + nonce))
        }
    }
    private func receivePreparedIntro(_ result: [String: Any]) {
        let lang = preferences.resolvedLanguage
        guard let nonce = result["nonce"] as? String, let frozen = proactiveRequests.removeValue(forKey: nonce) else { return }
        let wasCurrent = proactiveNonce == nonce
        guard result["committed"] as? Bool == true else {
            let cancelled = result["status"] as? String == "cancelled"
            let code = result["errorCode"] as? String ?? ""
            let scope = (result["scope"] as? String) ?? (frozen["scope"] as? String) ?? ""
            let url = (result["url"] as? String) ?? (frozen["url"] as? String) ?? ""
            if wasCurrent, (code == "context" || code == "verify"), !scope.isEmpty {
                finishIntro(nonce, as: .failed, message: L10n.t("页面已更新，正在刷新导读…", "Page updated; refreshing overview…", lang))
                if onProactivePageChanged?(scope) == true {
                    return
                }
            }
            if cancelled || code == "cancelled" || code == "setup" {
                finishIntro(nonce, as: .cancelled, message: "")
                if !scope.isEmpty && !url.isEmpty {
                    onProactiveCancelled?(scope, url)
                }
                return
            }
            let message: String
            switch code {
            case "model_selection": message = L10n.t("视频导读模型暂不可用，可点“重新读取”重试。", "Video overview model unavailable; click Retry.", lang)
            case "context", "verify": message = L10n.t("页面仍在变化，可点“重新读取”生成导读。", "Page kept changing; click Retry for overview.", lang)
            case "model": message = L10n.t("模型未返回有效导读，可点“重新读取”重试。", "Model response incomplete; click Retry.", lang)
            case "format": message = L10n.t("返回格式异常，可点“重新读取”重试。", "Malformed response; click Retry.", lang)
            default: message = L10n.t("导读暂未生成，可直接提问或点“重新读取”。", "Overview incomplete; ask directly or click Retry.", lang)
            }
            finishIntro(nonce, as: .failed, message: message)
            onProactiveFailed?(scope, url, code)
            return
        }
        guard let scope = result["scope"] as? String,
              frozen["scope"] as? String == scope, frozen["documentId"] as? String == result["documentId"] as? String,
              CompanionPrivacy.sameDocumentURL(frozen["url"] as? String ?? "", result["url"] as? String ?? ""),
              let text = result["intro"] as? String, !text.isEmpty, text.count <= 800 else {
            finishIntro(nonce, as: .failed, message: L10n.t("页面已切换，已忽略旧导读。", "Tab changed; ignored stale overview.", lang)); return
        }
        let isReload = (frozen["_isReloadRefresh"] as? Bool) == true
        if wasCurrent {
            finishIntro(nonce, as: .ready, message: isReload
                ? L10n.t("✨ 页面已刷新，已重新整理导读。", "✨ Page refreshed; updated overview ready.", lang)
                : L10n.t("✨ 已为你整理导读。", "✨ Page overview ready.", lang))
            onProactiveCommitted?(scope)
        }
        let model = result["model"] as? String ?? "SafaPi"
        let introHint = ConversationContextHint(
            title: result["title"] as? String,
            url: result["url"] as? String,
            nativeTabGroup: currentConversationContext?(scope)?.nativeTabGroup
        )
        if wasCurrent && scope == conversationScope && frozen["_hostGeneration"] as? String == conversationGeneration.uuidString {
            transcript.upsertPreparedAssistant(
                text: text,
                model: model,
                id: nonce,
                sourceTitle: result["title"] as? String ?? "",
                sourceURL: result["url"] as? String ?? "",
                replaceExistingForSameURL: isReload
            )
            if nativeScopeBound && !deletedScopes.contains(scope) {
                try? conversations.save(transcript, key: scope, ephemeral: archiveIsEphemeral, sessionFile: boundSessionFile, context: introHint)
            }
        } else if scope != conversationScope, let ephemeral = frozen["_hostEphemeral"] as? Bool {
            do {
                var saved = try conversations.load(key: scope, ephemeral: ephemeral)
                guard (saved.sessionFile ?? "") == frozen["_hostSessionFile"] as? String else { return }
                saved.transcript.upsertPreparedAssistant(
                    text: text,
                    model: model,
                    id: nonce,
                    sourceTitle: result["title"] as? String ?? "",
                    sourceURL: result["url"] as? String ?? "",
                    replaceExistingForSameURL: isReload
                )
                try conversations.save(saved.transcript, key: scope, ephemeral: ephemeral, sessionFile: saved.sessionFile, context: introHint)
            } catch { conversationError = "导读已在原对话保存，显示记录未能更新。请先保留原对话文件。" }
        }
        if wasCurrent, let plan = result["videoPlan"] as? [String: Any] { onPreparedVideoPrompts?(plan, scope) }
        if wasCurrent, let doc = result["documentId"] as? String,
           let rawHighlights = result["pageHighlights"] as? [[String: Any]], !rawHighlights.isEmpty {
            let items = rawHighlights.compactMap { row -> [String: String]? in
                guard let eid = row["elementId"] as? String, let quote = row["quote"] as? String, let note = row["note"] as? String else { return nil }
                return ["elementId": eid, "quote": quote, "note": note, "kind": (row["kind"] as? String) ?? "key"]
            }
            if !items.isEmpty { onPreparedPageHighlights?(doc, items, scope) }
        }
        if wasCurrent, let doc = result["documentId"] as? String,
           let rawActions = result["suggestedActions"] as? [[String: Any]], !rawActions.isEmpty {
            onPreparedSuggestedActions?(doc, rawActions, scope)
        }
        Task { @MainActor [weak self] in await self?.refreshStateOnly() }
    }

    func isIssuedVideoChaptersRequest(_ nonce: String, scope: String) -> Bool {
        videoChaptersRequests[nonce]?["scope"] as? String == scope && videoChaptersNonce == nonce
    }

    @discardableResult
    func prepareVideoChapters(scope: String, documentID: String, url: String) async -> Bool {
        guard connectionState == .ready, nativeScopeBound, !isSwitchingConversation, conversationScope == scope,
              manualPromptPreparation == nil, !transcript.isStreaming,
              videoChaptersNonce == nil, videoChaptersRequests.count < 64 else { return false }
        let nonce = UUID().uuidString
        guard videoChaptersPreparation.begin(nonce) else { return false }
        videoChaptersRequests[nonce] = ["scope": scope, "documentId": documentID, "url": url]
        videoChaptersDeadlineTask?.cancel()
        videoChaptersDeadlineTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard let self else { return }
            guard self.videoChaptersPreparation.expire(nonce) else { return }
            self.videoChaptersRequests.removeValue(forKey: nonce)
            self.onVideoChaptersFailed?(scope, documentID, "timeout")
            self.sendVideoChaptersCancellation(nonce: nonce)
        }
        do {
            let id = nextRequestID()
            let response = try await sendCommand(
                id: id,
                payload: PiRpcEncoder.prompt(id: id, message: "/safapi-video-chapters prepare " + nonce),
                timeoutSeconds: 55
            )
            if !response.success {
                videoChaptersRequests.removeValue(forKey: nonce)
                finishVideoChapters(nonce, as: .failed)
                onVideoChaptersFailed?(scope, documentID, "start_failed")
            }
        } catch {
            videoChaptersRequests.removeValue(forKey: nonce)
            finishVideoChapters(nonce, as: .failed)
            onVideoChaptersFailed?(scope, documentID, "request_error")
            sendVideoChaptersCancellation(nonce: nonce)
        }
        return true
    }

    func cancelVideoChapters() {
        guard let nonce = videoChaptersNonce else { return }
        videoChaptersRequests.removeValue(forKey: nonce)
        finishVideoChapters(nonce, as: .cancelled)
        sendVideoChaptersCancellation(nonce: nonce)
    }

    private func finishVideoChapters(_ nonce: String, as phase: PreparationLifecycle.Phase) {
        guard videoChaptersPreparation.finish(nonce, as: phase) else { return }
        videoChaptersDeadlineTask?.cancel()
        videoChaptersDeadlineTask = nil
    }

    private func sendVideoChaptersCancellation(nonce: String) {
        guard transport != nil else { return }
        let generation = startTaskNonce
        Task { @MainActor [weak self] in
            guard let self, self.startTaskNonce == generation else { return }
            let id = self.nextRequestID()
            _ = try? await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-video-chapters cancel " + nonce))
        }
    }

    private func receiveVideoChapters(_ result: [String: Any]) {
        guard let nonce = result["nonce"] as? String,
              let frozen = videoChaptersRequests.removeValue(forKey: nonce) else { return }
        let wasCurrent = videoChaptersNonce == nonce
        let status = result["status"] as? String ?? "error"
        let scope = (result["scope"] as? String) ?? (frozen["scope"] as? String) ?? ""
        let doc = (result["documentId"] as? String) ?? (frozen["documentId"] as? String) ?? ""
        guard status == "ok",
              frozen["scope"] as? String == scope,
              frozen["documentId"] as? String == doc,
              let chapters = result["chapters"] as? [[String: Any]], !chapters.isEmpty else {
            let code = result["errorCode"] as? String ?? "error"
            finishVideoChapters(nonce, as: status == "cancelled" ? .cancelled : .failed)
            if wasCurrent, status != "cancelled" {
                onVideoChaptersFailed?(scope, doc, code)
            }
            onVideoChaptersReadinessChanged?()
            return
        }
        finishVideoChapters(nonce, as: .ready)
        if wasCurrent {
            let timelineSummary = (result["timelineSummary"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedSummary = (timelineSummary?.isEmpty == false) ? timelineSummary : nil
            let modelName = (result["model"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedModel = (modelName?.isEmpty == false) ? modelName : nil
            onPreparedVideoChapters?(chapters, resolvedSummary, resolvedModel, doc, scope)
        }
        onVideoChaptersReadinessChanged?()
    }

    func consumeTranslationBatchContext(nonce: String, scope: String) -> [String: Any]? {
        guard translationContinuations[nonce] != nil,
              let payload = translationRequests[nonce],
              payload["scope"] as? String == scope else {
            return nil
        }
        return payload
    }

    func requestTranslationBatch(scope: String, payload: [String: Any]) async throws -> TranslationBatchResult {
        guard connectionState == .ready, nativeScopeBound, !isSwitchingConversation, conversationScope == scope else {
            throw PiClientError.commandFailed("Backend is not ready for translation")
        }
        let nonce = UUID().uuidString
        var enriched = payload
        enriched["scope"] = scope
        translationRequests[nonce] = enriched

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                translationContinuations[nonce] = continuation
                let deadline = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(50)) } catch { return }
                    guard let self else { return }
                    if let pending = self.translationContinuations.removeValue(forKey: nonce) {
                        self.translationRequests.removeValue(forKey: nonce)
                        self.translationDeadlineTasks.removeValue(forKey: nonce)
                        pending.resume(throwing: PiClientError.commandFailed("Translation batch timed out"))
                        self.sendTranslationCancellation(nonce: nonce)
                    }
                }
                translationDeadlineTasks[nonce] = deadline
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        let id = self.nextRequestID()
                        let response = try await self.sendCommand(
                            id: id,
                            payload: PiRpcEncoder.prompt(id: id, message: "/safapi-translate batch " + nonce),
                            timeoutSeconds: 50
                        )
                        if !response.success, let pending = self.translationContinuations.removeValue(forKey: nonce) {
                            self.translationRequests.removeValue(forKey: nonce)
                            self.translationDeadlineTasks.removeValue(forKey: nonce)?.cancel()
                            pending.resume(throwing: PiClientError.commandFailed(response.error ?? "Translation command failed"))
                        }
                    } catch {
                        if let pending = self.translationContinuations.removeValue(forKey: nonce) {
                            self.translationRequests.removeValue(forKey: nonce)
                            self.translationDeadlineTasks.removeValue(forKey: nonce)?.cancel()
                            pending.resume(throwing: error)
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelTranslationBatch(nonce: nonce)
            }
        }
    }

    func cancelTranslationBatch(nonce: String) {
        translationDeadlineTasks.removeValue(forKey: nonce)?.cancel()
        translationRequests.removeValue(forKey: nonce)
        if let pending = translationContinuations.removeValue(forKey: nonce) {
            pending.resume(throwing: CancellationError())
        }
        sendTranslationCancellation(nonce: nonce)
    }

    func cancelAllTranslationBatches() {
        let nonces = Array(translationContinuations.keys)
        for nonce in nonces {
            translationDeadlineTasks.removeValue(forKey: nonce)?.cancel()
            translationRequests.removeValue(forKey: nonce)
            if let pending = translationContinuations.removeValue(forKey: nonce) {
                pending.resume(throwing: CancellationError())
            }
        }
        translationDeadlineTasks.removeAll()
        translationRequests.removeAll()
        if !nonces.isEmpty && transport != nil {
            let generation = startTaskNonce
            Task { @MainActor [weak self] in
                guard let self, self.startTaskNonce == generation else { return }
                let id = self.nextRequestID()
                _ = try? await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-translate cancel"))
            }
        }
    }

    private func sendTranslationCancellation(nonce: String) {
        guard transport != nil else { return }
        let generation = startTaskNonce
        Task { @MainActor [weak self] in
            guard let self, self.startTaskNonce == generation else { return }
            let id = self.nextRequestID()
            _ = try? await self.sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-translate cancel " + nonce))
        }
    }

    private func receiveTranslationResult(_ result: [String: Any]) {
        guard let nonce = result["nonce"] as? String else { return }
        translationDeadlineTasks.removeValue(forKey: nonce)?.cancel()
        let frozen = translationRequests.removeValue(forKey: nonce)
        guard let continuation = translationContinuations.removeValue(forKey: nonce) else { return }

        let status = result["status"] as? String ?? "error"
        if status == "cancelled" {
            continuation.resume(throwing: CancellationError())
            return
        }
        guard status == "ok",
              let rawItems = result["translations"] as? [[String: Any]],
              (frozen?["scope"] as? String) == (result["scope"] as? String) else {
            let code = result["errorCode"] as? String ?? "error"
            continuation.resume(throwing: PiClientError.commandFailed("Translation failed (\(code))"))
            return
        }
        var mapped: [String: String] = [:]
        for item in rawItems {
            if let id = item["id"] as? String, let text = item["text"] as? String {
                mapped[id] = text
            }
        }
        let modelName = (result["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        continuation.resume(returning: TranslationBatchResult(translations: mapped, modelName: modelName))
    }
    func refreshDecisionStatus() async { await decisionCommand("status") }
    func testDecisionConnection() async { await decisionCommand("test") }
    func saveDecisionKey(_ key: String) async {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decisionBusy, !value.isEmpty, value.count <= 4096, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { decisionError = "请输入有效的 Decision API Key"; return }
        let nonce = UUID().uuidString
        decisionSecret = (nonce, value)
        defer { decisionSecret = nil }
        await decisionCommand("save " + nonce)
    }
    private func decisionCommand(_ action: String) async {
        guard !decisionBusy else { return }
        decisionBusy = true; decisionError = nil
        defer { decisionBusy = false }
        do {
            try await startIfNeeded()
            let id = nextRequestID()
            let response = try await sendCommand(id: id, payload: PiRpcEncoder.prompt(id: id, message: "/safapi-decision " + action), timeoutSeconds: 22)
            if !response.success { decisionError = "Decision 配置请求失败" }
        } catch { decisionError = "暂时无法连接 Decision 模块" }
    }

    // MARK: - Chat & Session Operations

    @discardableResult
    func deliverPreloadedTimelineSummary(
        userDisplayText: String,
        summary: String,
        model: String?,
        sourceTitle: String,
        sourceURL: String,
        expectedOrigin: ConversationOrigin? = nil
    ) -> Bool {
        guard !Task.isCancelled, !isStoppingNativeConversation, !isSwitchingConversation else { return false }
        if let expectedOrigin, !acceptsConversationOrigin(expectedOrigin) { return false }
        guard !transcript.isStreaming else { return false }
        let cleanUser = userDisplayText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty, !cleanSummary.isEmpty else { return false }
        cancelCompanionIntro()
        let messageID = UUID().uuidString
        let attachments: [ChatAttachmentSummary] = sourceURL.isEmpty ? [] : [
            ChatAttachmentSummary(
                id: messageID + "-tab",
                label: sourceTitle.isEmpty ? sourceURL : sourceTitle,
                detail: sourceURL,
                kind: .tabLink
            )
        ]
        let cleanModel = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = (cleanModel?.isEmpty == false)
            ? cleanModel!
            : currentDisplayModelName(for: preferences.resolvedLanguage)
        let now = Date()
        transcript.appendLocalUserMessage(displayText: cleanUser, attachments: attachments, id: messageID, timestamp: now)
        transcript.appendPreparedAssistant(
            text: cleanSummary,
            model: resolvedModel,
            id: messageID + "-preloaded",
            timestamp: now.addingTimeInterval(0.001),
            sourceTitle: sourceTitle,
            sourceURL: sourceURL
        )
        persistCurrentConversation(force: true)
        return true
    }

    func sendPrompt(
        userText: String,
        displayText: String? = nil,
        attachments: [SafariContextAttachment],
        displayedAttachments: [SafariContextAttachment]? = nil,
        awarenessHeader: String? = nil,
        streamingBehavior: PiStreamingBehavior? = nil,
        expectedScope: String? = nil,
        expectedOrigin: ConversationOrigin? = nil,
        localMessageID: String? = nil
    ) async -> Bool {
        guard !Task.isCancelled, !isStoppingNativeConversation else { return false }
        if let expectedOrigin, !acceptsConversationOrigin(expectedOrigin) { return false }
        cancelCompanionIntro(); cancelVideoChapters()
        let trimmedText = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty || !attachments.isEmpty else { return false }
        if let command = trimmedText.split(whereSeparator: { $0.isWhitespace }).first,
           ["/safapi-scope", "/safapi-workspace", "/safapi-decision", "/safapi-intro", "/safapi-video-chapters", "/safapi-translate", "/safapi-original-search", "/safapi-analysis", "/safari-pi-selftest"].contains(String(command)) {
            transcript.appendNotice("这项内部操作请通过对应设置或会话控件使用。", severity: .warning); return false
        }
        if expectedScope != nil && isSwitchingConversation { return false }

        do {
            try await startIfNeeded()
        } catch {
            guard !Task.isCancelled, expectedOrigin == nil || expectedOrigin == captureConversationOrigin() else { return false }
            transcript.appendNotice("无法启动 Pi：\(error.localizedDescription)", severity: .error)
            return false
        }

        if expectedScope == nil && !nativeScopeBound { await scopeTask?.value }
        guard !Task.isCancelled, !isSwitchingConversation, !isStoppingNativeConversation, nativeScopeBound, !deletedScopes.contains(conversationScope), requestedScope == conversationScope,
              expectedScope == nil || expectedScope == conversationScope,
              expectedOrigin == nil || expectedOrigin == captureConversationOrigin() else { return false }
        let lang = self.preferences.resolvedLanguage
        let modelInputMessage = trimmedText.isEmpty ? L10n.t("请结合附带的 Safari 上下文、文件或图片进行梳理或解答。", "Please analyze or answer using the attached Safari context, files, or images.", lang) : trimmedText
        let customBubble = displayText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bubbleMessage = (customBubble?.isEmpty == false) ? customBubble! : modelInputMessage
        let composedMessage = SafariContextComposer.composePrompt(
            userInput: modelInputMessage,
            attachments: attachments,
            awarenessHeader: awarenessHeader
        )
        let media = AttachmentStagingService.buildPromptMedia(
            from: attachments,
            includeAudio: activeBackend.preset.protocolType == .acp
        )
        let summaries = (displayedAttachments ?? attachments).map { $0.summary(for: lang) }

        // Do not assign a queued/steered Send to the still-running previous agent loop.
        let submissionOrigin = captureConversationOrigin()
        let submittedWhileBusy = hasNativeConversationWork
        if !submittedWhileBusy { nativeBrowserToolsRevoked = false }
        invalidateAnalysisTurn()
        let submissionNonce = manualSubmissionNonce
        let messageID = localMessageID ?? UUID().uuidString
        transcript.appendLocalUserMessage(displayText: bubbleMessage, attachments: summaries, id: messageID)
        if localManualPromptIDs.insert(messageID).inserted { localManualPromptOrder.append(messageID) }
        if localManualPromptOrder.count > 2_048 { localManualPromptIDs.remove(localManualPromptOrder.removeFirst()) }

        let effectiveBehavior: PiStreamingBehavior? = transcript.isStreaming
            ? (streamingBehavior ?? .followUp)
            : nil

        guard let dispatchBinding = nativeBindingStamp() else { return false }
        let reqId = nextRequestID()
        let terminalAtDispatch = nativeTerminalSequence
        let priorRunPending = nativeRunAwaitingTerminal
        var definiteNoRun = false
        nativeManualDispatchEpoch &+= 1
        pendingPromptDispatches.insert(reqId); nativeRunAwaitingTerminal = true
        defer {
            pendingPromptDispatches.remove(reqId); cancelledPromptDispatches.remove(reqId)
            if nativeBindingStamp() == dispatchBinding {
                if definiteNoRun && !priorRunPending && pendingPromptDispatches.isEmpty && !transcript.isStreaming {
                    nativeRunAwaitingTerminal = false
                }
                reconcileRequestedConversationWhenIdle()
            }
        }
        do {
            let cmd = try PiRpcEncoder.prompt(
                id: reqId,
                message: composedMessage,
                images: media.images,
                audio: media.audio,
                streamingBehavior: effectiveBehavior
            )
            let response = try await sendCommand(id: reqId, payload: cmd)
            // Once bytes have been dispatched, a presentation switch/task cancellation
            // cannot retract them. Attribute the ACK and persistence to the native binding.
            guard acceptsNativeBinding(dispatchBinding) else { return false }
            if cancelledPromptDispatches.contains(reqId) { definiteNoRun = true; return false }
            if !response.success {
                definiteNoRun = true
                transcript.appendNotice(L10n.t("发送失败：\(response.error ?? "未知错误")", "Send failed: \(response.error ?? "Unknown error")", lang), severity: .error)
            } else {
                persistCurrentConversation()
                if let data = response.dataJSON, let disposition = try? PiRpcParser.decodePromptDisposition(from: data) {
                    if disposition == .started, !submittedWhileBusy, manualSubmissionNonce == submissionNonce,
                       let origin = submissionOrigin, acceptsConversationOrigin(origin) { analysisTurn.begin(origin: origin) }
                    // Queued/steered/unknown starts remain fail-closed until a fresh idle manual submission.
                    if disposition == .handled { definiteNoRun = true; await refreshStateOnly() }
                }
                if nativeTerminalSequence != terminalAtDispatch { verifyNativeIdleAndReconcile() }
            }
            return response.success
        } catch {
            guard acceptsNativeBinding(dispatchBinding) else { return false }
            if cancelledPromptDispatches.contains(reqId) { definiteNoRun = true; return false }
            nativeIdleUnconfirmed = true
            transcript.appendNotice(L10n.t("发送确认失败：\(error.localizedDescription)。已发送的请求不会自动重发；可等待或手动停止。", "Send acknowledgement failed: \(error.localizedDescription). Wait or stop manually.", lang), severity: .error)
            return false
        }
    }

    @discardableResult
    func abortCurrentRun(target: NativeRunStopTarget? = nil) async -> Bool {
        guard let target = target ?? captureNativeStopTarget(), acceptsNativeStopTarget(target) else { return false }
        if isStoppingNativeConversation {
            if nativeStopTarget == target {
                return await withCheckedContinuation {
                    nativeStopWaiters.append($0)
                    if disableChildLaunch { fixtureStopJoinHandler?() }
                }
            }
            return false
        }
        guard transport != nil || (disableChildLaunch && fixtureCommandHandler != nil) else { return false }
        let nonce = UUID(); nativeStopNonce = nonce; nativeStopTarget = target
        isStoppingNativeConversation = true
        cancelPendingHostConfirmations()
        let dispatches = pendingPromptDispatches
        var acknowledged = false
        defer {
            if nativeStopNonce == nonce {
                nativeStopTarget = nil; isStoppingNativeConversation = false
                let waiters = nativeStopWaiters; nativeStopWaiters.removeAll()
                for waiter in waiters { waiter.resume(returning: acknowledged) }
                reconcileRequestedConversationWhenIdle()
            }
        }
        cancelCompanionIntro(); cancelVideoChapters(); invalidateAnalysisTurn()
        do {
            let clearId = nextRequestID()
            var cleared = false
            do {
                let clear = try await sendCommand(id: clearId, payload: try PiRpcEncoder.clearQueue(id: clearId), expectedStopTarget: target)
                cleared = clear.success
            } catch { /* Still attempt the one explicitly requested abort on this same target. */ }
            guard acceptsNativeStopTarget(target), nativeStopNonce == nonce else { return false }
            if !cleared { transcript.appendNotice(L10n.t("排队问题清理未获得确认，仍尝试停止原生成。", "Queue clear unconfirmed; still attempting to stop.", self.preferences.resolvedLanguage), severity: .warning) }
            let abortId = nextRequestID()
            let response = try await sendCommand(id: abortId, payload: try PiRpcEncoder.abort(id: abortId), expectedStopTarget: target)
            guard acceptsNativeStopTarget(target), nativeStopNonce == nonce else { return false }
            if response.success {
                cancelledPromptDispatches.formUnion(dispatches)
                nativeRunAwaitingTerminal = false; nativeIdleUnconfirmed = false
                acknowledged = cleared
                verifyNativeIdleAndReconcile()
            } else {
                transcript.appendNotice(L10n.t("停止请求未获得确认，未声称生成已停止。", "Stop request unconfirmed.", self.preferences.resolvedLanguage), severity: .warning)
            }
            return acknowledged
        } catch {
            guard acceptsNativeStopTarget(target), nativeStopNonce == nonce else { return false }
            transcript.appendNotice(L10n.t("中止运行失败：\(error.localizedDescription)", "Abort failed: \(error.localizedDescription)", self.preferences.resolvedLanguage), severity: .warning)
            return false
        }
    }

    func newSession() async {
        guard !hasNativeConversationWork, displayedConversationScope == conversationScope else { return }
        let lang = self.preferences.resolvedLanguage
        conversationGeneration = UUID(); cancelCompanionIntro(); cancelVideoChapters(); invalidateAnalysisTurn()
        if connectionState == .stopped {
            transcript.appendNotice(L10n.t("请先连接 Pi，再新建对话。", "Connect backend before starting a new chat.", lang), severity: .info); return
        }
        guard connectionState == .ready, nativeScopeBound, !isSwitchingConversation, scopeTask == nil else { return }
        let nonce = UUID(), originScope = conversationScope
        scopeTaskNonce = nonce; isSwitchingConversation = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.scopeTaskNonce == nonce {
                    self.scopeTask = nil
                    if self.requestedScope != self.conversationScope || !self.nativeScopeBound {
                        self.requestConversation(self.requestedScope)
                    } else { self.isSwitchingConversation = false; self.onConversationActivated?() }
                }
            }
            do {
                let id = self.nextRequestID()
                let response = try await self.sendCommand(id: id, payload: try PiRpcEncoder.newSession(id: id))
                guard self.scopeTaskNonce == nonce, !Task.isCancelled else { return }
                guard response.success else { throw PiClientError.commandFailed(response.error ?? L10n.t("新建会话已取消", "New chat cancelled", lang)) }
                guard let data = response.dataJSON else { throw PiClientError.commandFailed(L10n.t("新建会话缺少确认", "New chat unconfirmed", lang)) }
                let result = try PiRpcParser.decodeNewSessionResult(from: data)
                if result.cancelled { return } // Runtime explicitly kept the old session; do not clear its visible history or bookmark.
                // Hold the same scope fence across metadata refresh; no other scope job can change its bookmark.
                self.resetNativeWork(); self.nativeScopeBound = false
                self.transcript.reset(); self.a2uiStore.clear(scope: originScope); self.pendingExtensionDialog = nil; self.extensionStatusText = nil
                try await self.syncInitialSessionMetadata()
                guard self.scopeTaskNonce == nonce, !Task.isCancelled else { return }
                self.boundSessionFile = self.sessionState?.sessionFile
                try self.conversations.save(self.transcript, key: originScope, ephemeral: self.archiveIsEphemeral, sessionFile: self.boundSessionFile)
                self.nativeScopeBound = true
            } catch {
                if self.scopeTaskNonce == nonce, !Task.isCancelled {
                    self.conversationError = L10n.t("新建会话未完成，请重新连接。", "New chat failed; please reconnect.", lang)
                    self.transcript.appendNotice(L10n.t("新建会话未完成，原始会话文件仍保留。", "New chat incomplete; previous session preserved.", lang), severity: .error)
                    // Do not automatically retry a failed native operation or bind an uncertain session.
                    self.scopeTaskNonce = UUID(); self.scopeTask = nil; self.nativeScopeBound = false; self.nativeReplacementUncertain = true
                }
            }
        }
        scopeTask = task
        await task.value
    }

    func selectBackend(_ kind: AgentBackendKind) async {
        guard maySwitchBackendOrRuntime else { return }
        runtimeManager.refreshStatus()
        let detected = Self.detectAllBackends(paths: runtimePaths, preferences: preferences)
        detectedBackends = detected
        guard kind != activeBackend else { return }
        stop()
        conversationError = nil
        preferences.backendKind = kind
        activeBackend = kind
        detectedPiPath = detected[kind]
        availableModels = []
        availableThinkingLevels = ["off"]
        sessionState = nil
        sessionStats = nil
        do {
            try await startIfNeeded()
        } catch {
            transcript.appendNotice(L10n.t("切换后端失败：\(error.localizedDescription)", "Failed to switch backend: \(error.localizedDescription)", preferences.resolvedLanguage), severity: .warning)
        }
    }

    func selectModel(_ model: PiModelInfo) async {
        guard mayChangeNativeConfiguration else { return }
        let lang = preferences.resolvedLanguage
        do {
            try await startIfNeeded()
            let reqId = nextRequestID()
            let cmd = try PiRpcEncoder.setModel(id: reqId, provider: model.provider, modelId: model.id)
            let response = try await sendCommand(id: reqId, payload: cmd)
            if response.success {
                await refreshStateOnly()
                await refreshThinkingLevelsOnly()
                guard let actual = sessionState?.model, actual.qualifiedKey == model.qualifiedKey,
                      let thinking = sessionState?.thinkingLevel else { throw PiClientError.commandFailed(L10n.t("模型切换未确认。", "Model switch unconfirmed.", lang)) }
                preferences.setModelChoice(CompanionModelChoice(provider: actual.provider, id: actual.id, thinkingLevel: thinking), for: activeBackend)
            } else {
                transcript.appendNotice(L10n.t("切换模型失败：\(response.error ?? "未知错误")", "Failed to switch model: \(response.error ?? "Unknown error")", lang), severity: .warning)
            }
        } catch {
            transcript.appendNotice(L10n.t("切换模型失败：\(error.localizedDescription)", "Failed to switch model: \(error.localizedDescription)", lang), severity: .warning)
        }
    }

    func selectThinkingLevel(_ level: String) async {
        guard mayChangeNativeConfiguration else { return }
        let lang = preferences.resolvedLanguage
        do {
            try await startIfNeeded()
            let reqId = nextRequestID()
            let cmd = try PiRpcEncoder.setThinkingLevel(id: reqId, level: level)
            let response = try await sendCommand(id: reqId, payload: cmd)
            if response.success {
                await refreshStateOnly()
                guard let actual = sessionState?.model, sessionState?.thinkingLevel == level else { throw PiClientError.commandFailed(L10n.t("思考档位切换未确认。", "Thinking level change unconfirmed.", lang)) }
                preferences.setModelChoice(CompanionModelChoice(provider: actual.provider, id: actual.id, thinkingLevel: level), for: activeBackend)
            } else {
                transcript.appendNotice(L10n.t("切换思考深度失败：\(response.error ?? "未知错误")", "Failed to change thinking level: \(response.error ?? "Unknown error")", lang), severity: .warning)
            }
        } catch {
            transcript.appendNotice(L10n.t("切换思考深度失败：\(error.localizedDescription)", "Failed to change thinking level: \(error.localizedDescription)", lang), severity: .warning)
        }
    }

    func refreshSessionStats() async {
        guard transport != nil, connectionState == .ready else { return }
        do {
            let reqId = nextRequestID()
            let response = try await sendCommand(id: reqId, payload: try PiRpcEncoder.getSessionStats(id: reqId))
            if response.success, let data = response.dataJSON {
                sessionStats = try? PiRpcParser.decodeSessionStats(from: data)
            }
        } catch {
            // Non-fatal telemetry refresh
        }
    }

    func respondToExtensionDialog(value: String? = nil, confirmed: Bool? = nil, cancelled: Bool = false) {
        guard let req = pendingExtensionDialog else { return }
        if req.id.hasPrefix("host-confirm-") {
            pendingExtensionDialog = nil
            if let continuation = hostConfirmContinuations.removeValue(forKey: req.id) {
                continuation.resume(returning: !cancelled && confirmed == true)
            }
            return
        }
        guard let transport else {
            pendingExtensionDialog = nil
            return
        }
        pendingExtensionDialog = nil

        do {
            let payload: Data
            if cancelled {
                payload = try PiRpcEncoder.extensionUICancelResponse(id: req.id)
            } else if let confirmed {
                payload = try PiRpcEncoder.extensionUIConfirmResponse(id: req.id, confirmed: confirmed)
            } else {
                payload = try PiRpcEncoder.extensionUIValueResponse(id: req.id, value: value ?? "")
            }
            try transport.send(payload)
        } catch {
            transcript.appendNotice("回复扩展交互失败：\(error.localizedDescription)", severity: .warning)
        }
    }

    func requestHostConfirmation(title: String, message: String, scope: String) async -> Bool {
        guard conversationScope == scope,
              displayedConversationScope == scope,
              !isStoppingNativeConversation else {
            return false
        }
        let reqID = "host-confirm-\(UUID().uuidString)"
        let req = PiExtensionUIRequest(
            id: reqID,
            method: "confirm",
            title: title,
            message: message,
            options: [],
            placeholder: nil,
            prefill: nil,
            timeoutMs: 180_000
        )
        return await withCheckedContinuation { continuation in
            hostConfirmContinuations[reqID] = continuation
            pendingExtensionDialog = req
        }
    }

    func cancelPendingHostConfirmations() {
        let pending = hostConfirmContinuations
        hostConfirmContinuations.removeAll()
        for (reqID, continuation) in pending {
            if pendingExtensionDialog?.id == reqID {
                pendingExtensionDialog = nil
            }
            continuation.resume(returning: false)
        }
    }

    func notifyWorkspaceFolderChanged(scope: String, folderPath: String?) {
        guard scope == conversationScope else { return }
        if !nativeScopeBound || hasNativeConversationWork || isSwitchingConversation {
            pendingWorkspaceSyncScope = scope
            return
        }
        pendingWorkspaceSyncScope = nil
        let encoded = folderPath.map { Data($0.utf8).base64EncodedString() } ?? "none"
        let reqId = nextRequestID()
        let processNonce = startTaskNonce
        Task { @MainActor [weak self] in
            guard let self, self.startTaskNonce == processNonce else { return }
            if let cmd = try? PiRpcEncoder.prompt(id: reqId, message: "/safapi-workspace " + encoded) {
                _ = try? await self.sendCommand(id: reqId, payload: cmd)
            }
        }
    }

    private func flushPendingWorkspaceSyncIfIdle() {
        guard let target = pendingWorkspaceSyncScope,
              target == conversationScope,
              nativeScopeBound,
              !hasNativeConversationWork,
              !isSwitchingConversation else { return }
        pendingWorkspaceSyncScope = nil
        notifyWorkspaceFolderChanged(scope: target, folderPath: workspaceFolderForScope?(target))
    }

    // MARK: - Internal RPC Plumbing

    private func nextRequestID() -> String {
        nextRequestSequence += 1
        return "req-\(nextRequestSequence)"
    }

    private func sendCommand(
        id: String,
        payload: Data,
        timeoutSeconds: TimeInterval = 15,
        expectedStopTarget: NativeRunStopTarget? = nil
    ) async throws -> PiRpcResponse {
        if let expectedStopTarget, !acceptsNativeStopTarget(expectedStopTarget) { throw PiClientError.processNotRunning }
        if disableChildLaunch, let fixtureCommandHandler { return try await fixtureCommandHandler(payload) }
        guard let transport else {
            throw PiClientError.processNotRunning
        }

        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[id] = continuation

            do {
                try transport.send(payload)
            } catch {
                if let removed = pendingRequests.removeValue(forKey: id) {
                    removed.resume(throwing: error)
                }
                return
            }

            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard let self, let timedOut = self.pendingRequests.removeValue(forKey: id) else { return }
                timedOut.resume(throwing: PiClientError.timeout(id))
            }
        }
    }

    private func syncInitialSessionMetadata() async throws {
        let id = nextRequestID()
        let response = try await sendCommand(id: id, payload: PiRpcEncoder.getState(id: id))
        guard response.success, let data = response.dataJSON else {
            throw PiClientError.commandFailed("Pi get_state 失败：\(response.error ?? "缺少响应数据")")
        }
        sessionState = try PiRpcParser.decodeState(from: data)
        await refreshModelsOnly()
        await refreshThinkingLevelsOnly()
        await refreshCapabilities()
    }

    func refreshCapabilities() async {
        guard transport != nil else { return }
        let id = nextRequestID()
        do {
            let payload = try PiRpcEncoder.prompt(id: id, message: "/safapi-capabilities")
            let response = try await sendCommand(id: id, payload: payload)
            if !response.success { capabilityError = response.error ?? L10n.t("能力目录查询失败", "Failed to load capabilities", preferences.resolvedLanguage) }
        } catch { capabilityError = L10n.t("能力目录查询失败：\(error.localizedDescription)", "Failed to load capabilities: \(error.localizedDescription)", preferences.resolvedLanguage) }
    }

    @discardableResult private func refreshStateOnly() async -> Bool {
        let reqId = nextRequestID()
        guard let cmd = try? PiRpcEncoder.getState(id: reqId),
              let response = try? await sendCommand(id: reqId, payload: cmd),
              response.success,
              let data = response.dataJSON,
              let decoded = try? PiRpcParser.decodeState(from: data) else {
            return false
        }
        sessionState = decoded
        return true
    }

    private func refreshModelsOnly() async {
        let reqId = nextRequestID()
        guard let cmd = try? PiRpcEncoder.getAvailableModels(id: reqId),
              let response = try? await sendCommand(id: reqId, payload: cmd),
              response.success,
              let data = response.dataJSON,
              let models = try? PiRpcParser.decodeAvailableModels(from: data) else {
            return
        }
        availableModels = models
    }

    private func refreshThinkingLevelsOnly() async {
        let reqId = nextRequestID()
        guard let cmd = try? PiRpcEncoder.getAvailableThinkingLevels(id: reqId),
              let response = try? await sendCommand(id: reqId, payload: cmd),
              response.success,
              let data = response.dataJSON,
              let levels = try? PiRpcParser.decodeThinkingLevels(from: data) else {
            return
        }
        availableThinkingLevels = levels.isEmpty ? ["off"] : levels
    }

    private func handleIncomingLine(_ data: Data) {
        let record: PiRpcRecord
        do {
            record = try PiRpcParser.parseLine(data)
        } catch {
            appendStderrLine("JSONL parse warning: \(error.localizedDescription)")
            return
        }
        handleRecord(record)
    }

    private func handleRecord(_ record: PiRpcRecord) {
        let lang = self.preferences.resolvedLanguage
        switch record {
        case .response(let response):
            if let reqId = response.id,
               let continuation = pendingRequests.removeValue(forKey: reqId) {
                continuation.resume(returning: response)
            } else if !response.success, let err = response.error {
                transcript.appendNotice(L10n.t("Pi 指令错误：\(err)", "Command error: \(err)", lang), severity: .error)
            }

        case .thinkingLevelChanged(let level):
            if let current = sessionState {
                sessionState = PiSessionState(
                    model: current.model,
                    thinkingLevel: level,
                    isStreaming: current.isStreaming,
                    isCompacting: current.isCompacting,
                    sessionId: current.sessionId,
                    sessionFile: current.sessionFile,
                    sessionName: current.sessionName,
                    messageCount: current.messageCount,
                    pendingMessageCount: current.pendingMessageCount
                )
            }

        case .extensionUIRequest(let uiReq):
            handleExtensionUIRequest(uiReq)

        case .agentStart:
            nativeRunAwaitingTerminal = true
            transcript.apply(record, language: lang)
        case .agentSettled:
            nativeTerminalSequence &+= 1
            nativeRunAwaitingTerminal = false
            cancelPendingHostConfirmations()
            transcript.apply(record, language: lang)
            persistCurrentConversation()
            verifyNativeIdleAndReconcile()
            flushPendingWorkspaceSyncIfIdle()
            Task { @MainActor [weak self] in
                await self?.refreshSessionStats()
                self?.onProactiveReadinessChanged?()
                self?.onVideoChaptersReadinessChanged?()
            }

        default:
            transcript.apply(record, language: lang)
        }
    }

    /// Background generation can use its frozen materials, but never obtains authority
    /// over a different displayed page. A display change revokes browser access for that run.
    func executeNativeHostOperation(_ operation: String, args: [String: Any]) async -> [String: Any] {
        let denied: [String: Any] = ["ok": false, "error": "来源会话已切换，未读取或操作其他页面；可基于已提供的材料继续回答。"]
        guard let handler = onBridgeRequest else { return ["ok": false, "error": "SafaPi 桥接处理器未就绪"] }
        if operation == "ping" { return await handler(operation, args) }
        guard let binding = nativeBindingStamp(), let origin = captureConversationOrigin(),
              displayedConversationScope == binding.scope, !nativeBrowserToolsRevoked else { return denied }
        let result = await handler(operation, args)
        guard acceptsNativeBinding(binding), acceptsConversationOrigin(origin), !nativeBrowserToolsRevoked else { return denied }
        return result
    }

    private func handleExtensionUIRequest(_ req: PiExtensionUIRequest) {
        if req.method == "input", let title = req.title, let data = title.data(using: .utf8),
           let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any], payload["protocol"] as? String == "safapi-decision-key/1" {
            let secret = decisionSecret
            decisionSecret = nil
            let valid = secret != nil && secret?.nonce == payload["nonce"] as? String
            do {
                let response = valid ? try PiRpcEncoder.extensionUIValueResponse(id: req.id, value: secret!.value) : try PiRpcEncoder.extensionUICancelResponse(id: req.id)
                try transport?.send(response)
            } catch { decisionError = "密钥传递失败，请重试" }
            return
        }
        // Intercept bidirectional SafaPi tool requests from `safari-pi-bridge.ts`.
        if req.method == "input",
           let title = req.title,
           let titleData = title.data(using: .utf8),
           let payload = try? JSONSerialization.jsonObject(with: titleData) as? [String: Any],
           (payload["protocol"] as? String) == "safari-pi/1",
           let operation = payload["operation"] as? String {
            let args = (payload["args"] as? [String: Any]) ?? [:]
            let requestId = req.id
            let receiptProcess = startTaskNonce, receiptBinding = nativeBindingGeneration
            let receiptTransport = transport
            Task { @MainActor [weak self] in
                guard let self, self.startTaskNonce == receiptProcess, self.nativeBindingGeneration == receiptBinding else { return }
                let result = await self.executeNativeHostOperation(operation, args: args)
                guard self.startTaskNonce == receiptProcess, self.nativeBindingGeneration == receiptBinding,
                      let transport = self.transport, transport === receiptTransport,
                      let data = try? JSONSerialization.data(withJSONObject: result),
                      let jsonStr = String(data: data, encoding: .utf8),
                      let line = try? PiRpcEncoder.extensionUIValueResponse(id: requestId, value: jsonStr) else {
                    return
                }
                try? transport.send(line)
            }
            return
        }

        if req.isDialog {
            pendingExtensionDialog = req
            return
        }
        switch req.method {
        case "notify":
            let msg = req.message ?? ""
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-analysis/1" {
                receiveAnalysisStatus(obj); return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-original-search/1" {
                if let nonce = obj["nonce"] as? String, originalSearchResults[nonce] != nil { originalSearchResults[nonce] = obj }
                return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-intro/1" {
                receivePreparedIntro(obj); return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-video-chapters/1" {
                receiveVideoChapters(obj); return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-translate/1" {
                receiveTranslationResult(obj); return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-decision/1" {
                if let status = try? DecisionStatus.decode(data) { decisionStatus = status }
                else { decisionError = "Decision 模块返回了无效状态" }
                return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-scope/1" {
                scopeAcknowledgement = obj["id"] as? String
                scopeAcknowledgementFile = obj["sessionFile"] as? String
                scopeAcknowledgementEphemeral = obj["ephemeral"] as? Bool
                return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-workspace/1" {
                if let file = obj["sessionFile"] as? String, !file.isEmpty {
                    boundSessionFile = file
                }
                return
            }
            if let data = msg.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["protocol"] as? String == "safapi-capabilities/1" {
                do { runtimeCapabilities = try RuntimeCapabilities.decode(data); capabilityError = nil }
                catch { capabilityError = "运行时能力目录格式无效" }
                return
            }
            if msg.contains("\"safari-pi-selftest/1\"") {
                return
            }
            if !msg.isEmpty {
                let severity: NoticeSeverity = switch req.notifyType {
                case "error": .error
                case "warning": .warning
                default: .info
                }
                transcript.appendNotice(msg, severity: severity)
            }
        case "setStatus":
            extensionStatusText = req.statusText
        default:
            break
        }
    }

    private func appendStderrLine(_ line: String) {
        lastStderrLines.append(line)
        if lastStderrLines.count > 40 {
            lastStderrLines.removeFirst(lastStderrLines.count - 40)
        }
    }

    private func handleUnexpectedExit(status: Int32) {
        resetNativeWork()
        let lang = preferences.resolvedLanguage
        if nativeScopeBound && !archiveIsEphemeral && !deletedScopes.contains(conversationScope) {
            do {
                try conversations.save(
                    transcript,
                    key: conversationScope,
                    ephemeral: false,
                    sessionFile: boundSessionFile,
                    context: currentConversationContext?(conversationScope)
                )
            } catch { transcript.appendNotice(L10n.t("进程退出时显示记录未能保存，原始会话文件仍保留。", "Failed to save transcript when backend exited; existing session kept.", lang), severity: .error) }
        }
        conversationGeneration = UUID(); conversations.clearTransient(); if archiveIsEphemeral { conversationPreview = nil }; nativeScopeBound = false; boundSessionFile = nil; isSwitchingConversation = true
        cancelCompanionIntro(); cancelVideoChapters(); cancelAllTranslationBatches(); proactiveRequests.removeAll(); videoChaptersRequests.removeAll(); invalidateAnalysisTurn(); originalSearchResults.removeAll()
        let pending = pendingRequests
        pendingRequests.removeAll()
        for (_, continuation) in pending {
            continuation.resume(throwing: PiClientError.processNotRunning)
        }
        cancelPendingHostConfirmations()

        transport = nil
        childPID = nil
        pendingExtensionDialog = nil
        transcript.apply(.agentSettled(aborted: true), language: lang)

        let tail = lastStderrLines.last.map { " (\($0))" } ?? ""
        runtimeCapabilities = nil
        let message = L10n.t("\(activeBackend.displayName) 后台进程已退出（状态码 \(status)）\(tail)", "\(activeBackend.displayName) background process exited (status \(status))\(tail)", lang)
        connectionState = .error(message)
        transcript.appendNotice(message, severity: .error)
    }
}
