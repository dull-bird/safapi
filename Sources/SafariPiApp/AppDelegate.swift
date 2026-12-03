import AppKit
import Foundation
import SafariPiCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var preferences: CompanionPreferences!
    private var permissions: PermissionsManager!
    private var tracker: SafariWindowTracker!
    private var safariBridge: AppleEventsSafariBridge!
    private var tabMonitor: SafariTabMonitor!
    private var piBackend: PiRpcClient!
    private var proactive: ProactiveLearningCoordinator!
    private let performance = PerformanceMonitor()
    private var panelController: CompanionPanelController!
    private var hotkeyManager: GlobalHotkeyManager!
    private var menuController: AppMainMenuController?
    private var servicesProvider: SafaPiServicesProvider?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        preferences = CompanionPreferences()
        menuController = AppMainMenuController(preferences: preferences)
        menuController?.install()
        permissions = PermissionsManager()
        tracker = SafariWindowTracker()
        safariBridge = AppleEventsSafariBridge()
        let conversations = ConversationArchive()
        conversations.reconcileLegacyArchivesIfNeeded()
        tabMonitor = SafariTabMonitor(
            bridge: safariBridge,
            tracker: tracker,
            preferences: preferences,
            conversations: conversations
        )
        piBackend = PiRpcClient(preferences: preferences, conversations: conversations)
        piBackend.currentConversationContext = { [weak self] scope in
            guard let self else { return nil }
            return self.tabMonitor.workspace.contextHint(for: scope, registry: self.tabMonitor.registry)
        }
        proactive = ProactiveLearningCoordinator(tabs: tabMonitor, backend: piBackend)
        tabMonitor.companion.originalCaptions.search = { [weak piBackend] title in
            guard let piBackend else { throw CancellationError() }
            return try await piBackend.searchOriginalVideo(title: title)
        }
        tabMonitor.companion.onOpenReference = { [weak tabMonitor] url in tabMonitor?.openChatLink(url) }
        tabMonitor.companion.onSnapshotReady = { [weak self] in self?.proactive.consider() }
        tabMonitor.companion.onPolicyChange = { [weak self] in self?.proactive.cancel() }
        tabMonitor.companion.onAutomaticReadRequested = { [weak self] in self?.tabMonitor.schedulePreparation(force: true) }
        tabMonitor.companion.onPerformanceResumeRequested = { [weak self] in self?.performance.resetProtection() }
        piBackend.onProactiveStatus = { [weak self] text in self?.tabMonitor.companion.setProactiveStatus(text) }
        piBackend.onProactiveReadinessChanged = { [weak self] in self?.proactive.consider() }
        piBackend.onProactivePageChanged = { [weak self] scope in self?.proactive.handlePageChangedDuringIntro(scope: scope) ?? false }
        piBackend.onProactiveCommitted = { [weak self] scope in self?.proactive.handleIntroCommitted(scope: scope) }
        piBackend.onPreparedVideoPrompts = { [weak self] plan, scope in
            guard let self, let id = plan["planId"] as? String, let doc = plan["documentId"] as? String,
                  let entries = plan["entries"] as? [[String: String]] else { return }
            Task { @MainActor in
                do {
                    let applied = try await self.tabMonitor.companion.applyVideoPrompts(planID: id, documentID: doc, entries: entries, scope: scope)
                    if !applied { self.tabMonitor.companion.setProactiveStatus("摘要已生成，视频时间提示未更新。") }
                } catch { self.tabMonitor.companion.setProactiveStatus("摘要已生成，视频时间提示未更新。") }
            }
        }
        piBackend.onPreparedPageHighlights = { [weak self] doc, items, scope in
            guard let self else { return }
            Task { @MainActor in
                if let count = try? await self.tabMonitor.companion.applyPageHighlights(documentID: doc, items: items, scope: scope), count > 0 {
                    self.tabMonitor.companion.setProactiveStatus("已生成摘要，并在网页标出 \(count) 处重点。")
                }
            }
        }
        piBackend.onPreparedSuggestedActions = { [weak self] doc, items, scope in
            self?.tabMonitor.companion.applyAISuggestedActions(items, documentID: doc, scope: scope)
        }
        piBackend.onConversationActivated = { [weak self] in self?.tabMonitor.resumeOperations(); self?.proactive.consider() }
        tabMonitor.workspace.onChange = { [weak self] scope in
            guard let self else { return }
            self.tabMonitor.pauseOperations()
            self.tabMonitor.companion.setScope(scope)
            self.piBackend.requestConversation(scope)
        }

        tracker.onSafariTabHintChanged = { [weak self] in
            self?.tabMonitor.notifySafariHintChanged()
        }

        piBackend.onBridgeRequest = { [weak self] operation, args in
            guard let self else {
                return ["ok": false, "error": "SafaPi 正在退出"]
            }
            guard operation == "ping" || (self.piBackend.conversationScope == self.tabMonitor.workspace.scopeID
                && self.piBackend.displayedConversationScope == self.tabMonitor.workspace.scopeID) else {
                return ["ok": false, "error": "来源会话不在当前浏览上下文，未读取或操作其他页面"]
            }
            if operation == "analysis_context" {
                guard let nonce = args["nonce"] as? String, let stamp = self.piBackend.beginAnalysisAdmission(nonce: nonce) else {
                    return ["ok": false, "error": "独立分析关闭，或当前提问尚未成为可分析的独立轮次"]
                }
                defer { self.piBackend.discardAnalysisAdmission(nonce: nonce) }
                guard self.tabMonitor.companion.scopeID == stamp.origin.scope,
                      let source = await self.tabMonitor.companion.analysisSourceBinding(documentID: args["documentId"] as? String),
                      self.tabMonitor.companion.scopeID == stamp.origin.scope,
                      let data = self.piBackend.admitAnalysis(stamp: stamp, source: source) else { return ["ok": false, "error": "轮次已变化或来源无法核实"] }
                return ["ok": true, "data": data]
            }
            if operation == "analysis_validate" {
                guard let nonce = args["nonce"] as? String, let scope = args["scope"] as? String, let turn = args["turnID"] as? String,
                      let source = self.piBackend.boundAnalysis(nonce: nonce, scope: scope, turnID: turn) else { return ["ok": true, "data": ["valid": false]] }
                let valid = await self.tabMonitor.companion.validateAnalysisSource(source)
                return ["ok": true, "data": ["valid": valid && self.piBackend.boundAnalysis(nonce: nonce, scope: scope, turnID: turn) != nil]]
            }
            if operation == "intro_context" || operation == "intro_validate" { return await self.proactive.handle(operation: operation, args: args) }
            return await self.tabMonitor.handleBridgeOperation(operation: operation, args: args)
        }

        panelController = CompanionPanelController(
            tracker: tracker,
            permissions: permissions,
            safariBridge: safariBridge,
            tabMonitor: tabMonitor,
            piBackend: piBackend,
            performance: performance,
            preferences: preferences
        )
        menuController?.onNewConversation = { [weak self] in
            self?.panelController.showAndDock(focusPanel: true)
            self?.panelController.startNewPiSession()
        }

        proactive.isVisible = { [weak self] in self?.panelController.isVisible ?? false }
        panelController.onHide = { [weak self] in self?.proactive.cancel() }
        panelController.onShow = { [weak self] in
            self?.proactive.consider()
            Task { @MainActor [weak self] in await self?.tabMonitor.claimPendingSelection() }
        }
        panelController.onPanelActivated = { [weak self] in
            self?.proactive.consider()
            Task { @MainActor [weak self] in await self?.tabMonitor.claimPendingSelection() }
        }
        tabMonitor.onPendingSelectionCaptured = { [weak self] attachment in
            self?.panelController.presentation.stage(attachment)
        }
        tabMonitor.extensionBridge.onQuoteReceipt = { [weak self] receipt, attachment in
            guard let self, self.tabMonitor.extensionBridge.isResearchExtensionBundled else { return }
            let targetScope = self.tabMonitor.workspace.scopeForPhysicalTab(receipt.physicalTab)
            guard self.panelController.presentation.stage(
                attachment,
                forScope: targetScope,
                currentScope: self.piBackend.displayedConversationScope
            ) else {
                self.tabMonitor.noteExtensionQuoteRejected()
                self.panelController.showAndDock(focusPanel: true)
                return
            }
            let routedBackground = targetScope != nil && targetScope != self.piBackend.displayedConversationScope
            self.tabMonitor.noteExtensionQuoteCaptured(routedToBackgroundScope: routedBackground)
            self.panelController.showAndDock(focusPanel: true)
        }
        servicesProvider = SafaPiServicesProvider { [weak self] rawText in
            guard let self else { return }
            let fromSafari = self.tracker.frontmostApp == .safari || self.tracker.frontmostApp == .safariPi
            let active = fromSafari ? self.tabMonitor.registry.activeTab : nil
            let title = active?.title ?? ""
            let url = active?.url ?? ""
            guard let attachment = SafariContextAttachment.normalizedWebSelection(text: rawText, title: title, url: url) else { return }
            self.panelController.presentation.stage(attachment)
            self.panelController.showAndDock(focusPanel: true)
        }
        NSApp.servicesProvider = servicesProvider
        NSUpdateDynamicServices()
        hotkeyManager = GlobalHotkeyManager(
            onTrigger: { [weak self] in
                self?.panelController.toggleFromUserTrigger()
            },
            onCaptureSelection: { [weak self] in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let attachment = try? await self.tabMonitor.captureActiveSelection(includeLive: true) {
                        self.panelController.presentation.stage(attachment)
                    }
                    self.panelController.showAndDock(focusPanel: true)
                }
            }
        )
        _ = hotkeyManager.registerDefaultHotkey()

        setupStatusItem()
        tracker.start()
        tabMonitor.start()
        performance.start(backend: piBackend, tabs: tabMonitor)

        // Show panel immediately on initial launch so user can see status/permissions or dock right away.
        panelController.showAndDock(focusPanel: !permissions.isAccessibilityTrusted)

        if piBackend.autoStartPi, piBackend.detectedPiPath != nil {
            Task { @MainActor [weak self] in
                try? await self?.piBackend.startIfNeeded()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Dock/Finder reopen reuses the one existing companion, even when visible.
        // It must not toggle it off or create another panel for another Safari window.
        panelController?.showAndDock(focusPanel: true)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        performance.stop()
        piBackend.stop()
        tabMonitor.stop()
        if panelController.restoreSafariOnClose {
            panelController.restoreSavedSafariFrameIfNeeded()
        }
        permissions.stopPolling()
        hotkeyManager.unregister()
        tracker.stop()
    }

    /// Future-proof custom URL scheme entrypoint (`safari-pi://toggle`, `safari-pi://dock`, `safari-pi://hide`, `safari-pi://new-session`).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where ["safapi", "safari-pi"].contains(url.scheme?.lowercased() ?? "") {
            switch url.host {
            case "cite":
                tabMonitor.openChatLink(url)
            case "toggle":
                panelController.toggleFromUserTrigger()
            case "dock", "show":
                panelController.showAndDock(focusPanel: true)
            case "hide":
                panelController.hideAndOptionallyRestore()
            case "snap":
                panelController.snapNow()
            case "new-session":
                panelController.showAndDock(focusPanel: true)
                panelController.startNewPiSession()
            default:
                panelController.showAndDock(focusPanel: true)
            }
        }
    }

    // MARK: - Menu Bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "SafaPi")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "SafaPi（⌥⇧P 切换吸附面板）"
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleItem = NSMenuItem(
            title: panelController.isDockedEnabled ? "隐藏伴随面板 (⌥⇧P)" : "显示并吸附到 Safari (⌥⇧P)",
            action: #selector(handleTogglePanel),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let newChatItem = NSMenuItem(title: "开启新对话 (⌘N)", action: #selector(handleNewConversation), keyEquivalent: "")
        newChatItem.target = self
        menu.addItem(newChatItem)

        let snapItem = NSMenuItem(title: "立即吸附当前 Safari", action: #selector(handleSnapNow), keyEquivalent: "")
        snapItem.target = self
        menu.addItem(snapItem)

        if panelController.hasSavedOriginalSafariFrame {
            let restoreItem = NSMenuItem(title: "恢复 Safari 原宽", action: #selector(handleRestoreSafari), keyEquivalent: "")
            restoreItem.target = self
            menu.addItem(restoreItem)
        }

        menu.addItem(.separator())

        let autoAttachItem = NSMenuItem(title: "切回 Safari 自动吸附", action: #selector(handleToggleAutoAttach), keyEquivalent: "")
        autoAttachItem.target = self
        autoAttachItem.state = panelController.autoAttachWhenSafariActivates ? .on : .off
        menu.addItem(autoAttachItem)

        let autoShrinkItem = NSMenuItem(title: "自动缩窄 Safari 腾出空间", action: #selector(handleToggleAutoShrink), keyEquivalent: "")
        autoShrinkItem.target = self
        autoShrinkItem.state = panelController.autoShrinkSafari ? .on : .off
        menu.addItem(autoShrinkItem)

        let pinItem = NSMenuItem(title: "置顶图钉", action: #selector(handleTogglePin), keyEquivalent: "")
        pinItem.target = self
        pinItem.state = panelController.isPinnedOnTop ? .on : .off
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let piStatusItem = NSMenuItem(
            title: "Pi: \(piBackend.connectionState.label) (\(piBackend.currentDisplayModelName))",
            action: nil,
            keyEquivalent: ""
        )
        piStatusItem.isEnabled = false
        menu.addItem(piStatusItem)

        if piBackend.connectionState != .stopped {
            let stopPiItem = NSMenuItem(title: "停止 Pi 后台进程", action: #selector(handleStopPi), keyEquivalent: "")
            stopPiItem.target = self
            menu.addItem(stopPiItem)
        }

        if let mem = MemoryMetrics.currentProcess() {
            let memItem = NSMenuItem(title: "SafaPi 物理内存：\(mem.formattedPhysicalFootprint)", action: nil, keyEquivalent: "")
            memItem.isEnabled = false
            menu.addItem(memItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 SafaPi", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func handleTogglePanel() {
        panelController.toggleFromUserTrigger()
    }

    @objc private func handleNewConversation() {
        panelController.showAndDock(focusPanel: true)
        panelController.startNewPiSession()
    }

    @objc private func handleSnapNow() {
        panelController.showAndDock(focusPanel: false)
        panelController.snapNow()
    }

    @objc private func handleRestoreSafari() {
        panelController.restoreSavedSafariFrameIfNeeded()
    }

    @objc private func handleToggleAutoAttach() {
        panelController.autoAttachWhenSafariActivates.toggle()
    }

    @objc private func handleToggleAutoShrink() {
        panelController.autoShrinkSafari.toggle()
    }

    @objc private func handleTogglePin() {
        panelController.isPinnedOnTop.toggle()
    }

    @objc private func handleStopPi() {
        piBackend.stop()
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }
}

@objc final class SafaPiServicesProvider: NSObject {
    private let onSelection: @MainActor (String) -> Void

    init(onSelection: @escaping @MainActor (String) -> Void) {
        self.onSelection = onSelection
    }

    @objc func addSelectionToChat(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let raw = pboard.string(forType: .string)
            ?? pboard.string(forType: NSPasteboard.PasteboardType("public.utf8-plain-text"))
            ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            error.pointee = "没有可加入 SafaPi 的选中文字" as NSString
            return
        }
        let captured = String(trimmed.prefix(8_000))
        let handler = self.onSelection
        Task { @MainActor in
            handler(captured)
        }
    }
}

@MainActor
final class AppMainMenuController: NSObject {
    private let preferences: CompanionPreferences
    var onNewConversation: (() -> Void)?
    init(preferences: CompanionPreferences) { self.preferences = preferences }

    @objc private func startNewConversation() { onNewConversation?() }
    @objc private func increaseChatFont() { preferences.chatFontSize += 1 }
    @objc private func decreaseChatFont() { preferences.chatFontSize -= 1 }
    @objc private func resetChatFont() { preferences.chatFontSize = ChatTypography.defaultSize }

    /// Ensures standard Cmd+N/C/V/X/A/Z/W and SafaPi-local font shortcuts work cleanly inside an accessory app.
    func install() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "退出 SafaPi", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "对话")
        let newChatItem = NSMenuItem(title: "开启新对话", action: #selector(startNewConversation), keyEquivalent: "n")
        newChatItem.target = self
        newChatItem.keyEquivalentModifierMask = .command
        fileMenu.addItem(newChatItem)
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "显示")
        for (title, key, action) in [("放大聊天文字", "+", #selector(increaseChatFont)), ("放大聊天文字（等号键）", "=", #selector(increaseChatFont)), ("缩小聊天文字", "-", #selector(decreaseChatFont)), ("恢复默认字号", "0", #selector(resetChatFont))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self; item.keyEquivalentModifierMask = .command
            viewMenu.addItem(item)
        }
        viewItem.submenu = viewMenu; mainMenu.addItem(viewItem)

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}
