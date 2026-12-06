import Combine
import Foundation
import SafariPiCore
import SafariServices

/// Host-side bridge to the bundled sandboxed `SafaPiExtension.appex` Safari Web Extension.
/// Uses the App Group shared container (`0700` dir / `0600` files) and `DistributedNotificationCenter`.
/// Fails closed whenever the extension is not enabled or its state is stale.
@MainActor
final class SafariExtensionBridge: ObservableObject {
    @Published private(set) var snapshot: SafariExtensionSnapshot?
    @Published private(set) var isExtensionEnabledInSafari: Bool?
    @Published private(set) var ownedTempTabCount: Int = 0
    @Published private(set) var lastErrorMessage: String?

    var onSnapshotChanged: ((SafariExtensionSnapshot) -> Void)?
    var onQuoteReceipt: ((SafariExtensionQuoteReceipt, SafariContextAttachment) -> Void)?

    private(set) var tempTabTracker = OwnedTempTabTracker()

    private let sharedDirectoryOverride: URL?
    private let enableNotifications: Bool
    private let sharedContainerResolver: () -> URL?
    private var notificationTokens: [NSObjectProtocol] = []
    private var statusPollTask: Task<Void, Never>?
    private(set) var isRunning = false
    private var claimedReceiptIDs: [String] = []
    private var pendingCommandContinuations: [String: CheckedContinuation<SafariExtensionCommandResult?, Never>] = [:]

    init(
        sharedDirectoryOverride: URL? = nil,
        enableNotifications: Bool = true,
        sharedContainerResolver: @escaping () -> URL? = {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SafariExtensionConfig.appGroupID)
        }
    ) {
        self.sharedDirectoryOverride = sharedDirectoryOverride
        self.enableNotifications = enableNotifications
        self.sharedContainerResolver = sharedContainerResolver
    }

    /// Explicit research bundle only; an old installed extension or shared file cannot opt in.
    var isResearchExtensionBundled: Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "SafaPiSafariExtensionBundled") as? Bool == true,
              let plugins = Bundle.main.builtInPlugInsURL else { return false }
        return FileManager.default.fileExists(atPath: plugins.appendingPathComponent("SafaPiExtension.appex").path)
    }

    private var researchOrFixtureEnabled: Bool {
        sharedDirectoryOverride != nil || isResearchExtensionBundled
    }

    var isExtensionConnected: Bool {
        researchOrFixtureEnabled && snapshot?.isFresh() == true
    }

    var statusSummary: String {
        let lang = L10n.resolved()
        guard researchOrFixtureEnabled else { return L10n.t("无插件模式：基础功能无需 Safari 扩展。", "Plugin-free mode: core features require no Safari extension.", lang) }
        if let snap = snapshot, snap.isFresh() {
            return L10n.t("已收到扩展元数据（\(snap.tabs.count) 个标签）；物理身份绑定与自动清理尚未开放", "Received extension metadata (\(snap.tabs.count) tabs).", lang)
        }
        if let enabled = isExtensionEnabledInSafari {
            if enabled {
                return L10n.t("已在 Safari 启用，等待 Safari 同步标签状态", "Enabled in Safari; waiting for tab sync", lang)
            } else {
                return L10n.t("可选研究扩展未启用；不影响基础功能。", "Optional research extension not enabled; core features unaffected.", lang)
            }
        }
        return L10n.t("正在检查 Safari 扩展状态", "Checking Safari extension status", lang)
    }

    func start() {
        stop()
        guard researchOrFixtureEnabled else { return }
        isRunning = true
        if enableNotifications {
            let center = DistributedNotificationCenter.default()
            let stateToken = center.addObserver(
                forName: Notification.Name(SafariExtensionConfig.stateNotificationName),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reloadState()
                }
            }
            let quoteToken = center.addObserver(
                forName: Notification.Name(SafariExtensionConfig.quoteNotificationName),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.claimPendingQuote()
                }
            }
            let resultToken = center.addObserver(
                forName: Notification.Name(SafariExtensionConfig.commandResultNotificationName),
                object: nil,
                queue: nil
            ) { [weak self] note in
                let commandID = note.object as? String
                Task { @MainActor [weak self] in
                    self?.checkCommandResult(commandID: commandID)
                }
            }
            notificationTokens = [stateToken, quoteToken, resultToken]

            statusPollTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled, let self else { return }
                    self.refreshEnablementState()
                    self.reloadState()
                    self.claimPendingQuote()
                }
            }
            refreshEnablementState()
        }
        reloadState()
        claimPendingQuote()
    }

    func stop() {
        isRunning = false
        statusPollTask?.cancel()
        statusPollTask = nil
        let center = DistributedNotificationCenter.default()
        for token in notificationTokens {
            center.removeObserver(token)
        }
        notificationTokens.removeAll()
        let pending = pendingCommandContinuations
        pendingCommandContinuations.removeAll()
        for (_, cont) in pending {
            cont.resume(returning: nil)
        }
    }

    func refreshEnablementState() {
        guard researchOrFixtureEnabled, enableNotifications else { return }
        SFSafariExtensionManager.getStateOfSafariExtension(
            withIdentifier: SafariExtensionConfig.extensionBundleID
        ) { [weak self] state, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let state {
                    self.isExtensionEnabledInSafari = state.isEnabled
                    self.lastErrorMessage = nil
                } else if let error {
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }

    func openSafariExtensionPreferences() {
        guard isResearchExtensionBundled else { return }
        SFSafariApplication.showPreferencesForExtension(
            withIdentifier: SafariExtensionConfig.extensionBundleID
        ) { [weak self] error in
            Task { @MainActor [weak self] in
                if let error {
                    self?.lastErrorMessage = L10n.t("无法打开 Safari 扩展设置：\(error.localizedDescription)", "Could not open Safari Extensions settings: \(error.localizedDescription)", L10n.resolved())
                } else {
                    self?.lastErrorMessage = nil
                }
            }
        }
    }

    func sharedDirectory(create: Bool = false) -> URL? {
        guard researchOrFixtureEnabled else { return nil }
        let dir: URL
        if let override = sharedDirectoryOverride {
            dir = override
        } else if let container = sharedContainerResolver() {
            dir = container
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(SafariExtensionConfig.directoryName, isDirectory: true)
        } else {
            return nil
        }

        if create {
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        return dir
    }

    @discardableResult
    func reloadState(now: Date = Date()) -> SafariExtensionSnapshot? {
        guard let dir = sharedDirectory(create: false) else { return nil }
        let file = dir.appendingPathComponent(SafariExtensionConfig.stateFileName)
        guard let data = try? Data(contentsOf: file), data.count <= 2_000_000 else { return nil }
        guard let decoded = try? JSONDecoder().decode(SafariExtensionSnapshot.self, from: data),
              decoded.isValid else {
            return nil
        }
        let changed = decoded != snapshot
        snapshot = decoded
        if decoded.isFresh(now: now) {
            tempTabTracker.reconcile(with: decoded)
            ownedTempTabCount = tempTabTracker.records.count
            if changed {
                onSnapshotChanged?(decoded)
            }
        }
        return decoded
    }

    func claimPendingQuote(now: Date = Date()) {
        guard let dir = sharedDirectory(create: false) else { return }
        let file = dir.appendingPathComponent(SafariExtensionConfig.pendingQuoteFileName)
        guard FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: file), data.count <= 256_000 else {
            return
        }
        // Always consume pending quote atomically so stale/replayed files cannot loop.
        try? FileManager.default.removeItem(at: file)
        guard let receipt = try? JSONDecoder().decode(SafariExtensionQuoteReceipt.self, from: data),
              !claimedReceiptIDs.contains(receipt.receiptID),
              let attachment = receipt.validatedAttachment(now: now) else {
            return
        }
        claimedReceiptIDs.append(receipt.receiptID)
        if claimedReceiptIDs.count > 64 {
            claimedReceiptIDs.removeFirst(claimedReceiptIDs.count - 64)
        }
        onQuoteReceipt?(receipt, attachment)
    }

    func matchActiveTab(tabIndex: Int, url: String, now: Date = Date()) -> SafariPhysicalTabID? {
        // URL/index/active state cannot prove that an AppleEvents window is the
        // same WebExtension window (or that two asynchronous samples name one tab).
        // Do not bind a chat scope from these heuristics.
        return nil
    }

    func livePhysicalTabs(now: Date = Date()) -> (launchGeneration: String, profileID: String, tabIDs: Set<Int>)? {
        // The current single-profile, bounded inventory is diagnostic, not an
        // authoritative proof of closed tabs or the foreground profile.
        return nil
    }

    func sendCommand(
        _ command: SafariExtensionCommand,
        timeoutSeconds: TimeInterval = 3.0
    ) async -> SafariExtensionCommandResult? {
        // Only a read-only synchronization command is currently admitted.
        guard command.action == .syncNow, pendingCommandContinuations.isEmpty,
              UUID(uuidString: command.id) != nil,
              let dir = sharedDirectory(create: true) else { return nil }
        let cmdFile = dir.appendingPathComponent(SafariExtensionConfig.pendingCommandFileName)
        guard let encoded = try? JSONEncoder().encode(command) else { return nil }
        do {
            try encoded.write(to: cmdFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cmdFile.path)
        } catch {
            return nil
        }

        let resultFile = dir.appendingPathComponent("command-result-\(command.id).json")

        let result: SafariExtensionCommandResult? = await withCheckedContinuation { continuation in
            pendingCommandContinuations[command.id] = continuation
            Task { @MainActor [weak self] in
                let deadline = Date().addingTimeInterval(max(0.2, timeoutSeconds))
                while Date() < deadline {
                    guard let self else { return }
                    if self.pendingCommandContinuations[command.id] == nil {
                        return
                    }
                    self.checkCommandResult(commandID: command.id)
                    if self.pendingCommandContinuations[command.id] == nil {
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(120))
                }
                guard let self else { return }
                self.checkCommandResult(commandID: command.id)
                if let cont = self.pendingCommandContinuations.removeValue(forKey: command.id) {
                    cont.resume(returning: nil)
                }
            }
        }

        // Clean up any unclaimed command file still matching this command ID.
        if let existingData = try? Data(contentsOf: cmdFile),
           let existing = try? JSONDecoder().decode(SafariExtensionCommand.self, from: existingData),
           existing.id == command.id {
            try? FileManager.default.removeItem(at: cmdFile)
        }
        try? FileManager.default.removeItem(at: resultFile)
        return result
    }

    private func checkCommandResult(commandID: String?) {
        guard let commandID,
              pendingCommandContinuations[commandID] != nil,
              let dir = sharedDirectory(create: false) else { return }
        let resultFile = dir.appendingPathComponent("command-result-\(commandID).json")
        guard FileManager.default.fileExists(atPath: resultFile.path),
              let data = try? Data(contentsOf: resultFile),
              let decoded = try? JSONDecoder().decode(SafariExtensionCommandResult.self, from: data),
              decoded.commandID == commandID else {
            return
        }
        try? FileManager.default.removeItem(at: resultFile)
        if let cont = pendingCommandContinuations.removeValue(forKey: commandID) {
            cont.resume(returning: decoded)
        }
    }

    /// Creation is not admitted until WebExtension windows are bound to the exact native window.
    /// A timed-out creation must never be retried via a second browser route.
    func openOwnedTempTab(
        url: String,
        scopeID: String,
        activate: Bool = true
    ) async -> (record: OwnedTempTabRecord, windowID: Int, oneBasedIndex: Int)? {
        return nil
    }

    /// Tab metadata cannot establish absence of unsaved edits or atomic close preconditions.
    /// Keep the protocol endpoint fail-closed until those proofs are implemented and accepted.
    func closeOwnedTempTabs(
        scopeID: String,
        requestedTabIDs: Set<Int>? = nil,
        now: Date = Date()
    ) async -> [String: Any] {
        [
            "ok": false,
            "error": L10n.t("暂不支持自动关闭标签：尚不能核实未保存编辑和关闭竞态；未关闭任何标签", "Automatic tab closing is disabled: unsaved edits and close races cannot be verified.", L10n.resolved()),
            "closedCount": 0
        ]
    }

}
