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
    private var pageTranslator: PageTranslationController!
    private let workspaceTools = WorkspaceToolService()
    private let performance = PerformanceMonitor()
    private var panelController: CompanionPanelController!
    private var hotkeyManager: GlobalHotkeyManager!
    private var menuController: AppMainMenuController?
    private var servicesProvider: SafaPiServicesProvider?
    private var languageObserver: Any?
    private var lastInstalledLanguage: ResolvedAppLanguage?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        preferences = CompanionPreferences()
        menuController = AppMainMenuController(preferences: preferences)
        let initialLang = L10n.resolved()
        lastInstalledLanguage = initialLang
        menuController?.install(language: initialLang)
        languageObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshLanguageMenusIfNeeded()
            }
        }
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
        tabMonitor.hasLiveUserConversation = { [weak piBackend] scope in
            guard let piBackend, piBackend.displayedConversationScope == scope else { return false }
            return piBackend.displayedTranscript.entries.contains { $0.role == .user }
        }
        piBackend.currentConversationContext = { [weak self] scope in
            guard let self else { return nil }
            return self.tabMonitor.workspace.contextHint(for: scope, registry: self.tabMonitor.registry)
        }
        piBackend.workspaceFolderForScope = { [weak self] scope in
            guard let self else { return nil }
            return conversations.workspaceFolder(for: scope, ephemeral: self.preferences.piEphemeralSession)
        }
        proactive = ProactiveLearningCoordinator(tabs: tabMonitor, backend: piBackend)
        pageTranslator = PageTranslationController(tabs: tabMonitor, backend: piBackend, bridge: safariBridge, preferences: preferences)
        tabMonitor.companion.originalCaptions.search = { [weak piBackend] title in
            guard let piBackend else { throw CancellationError() }
            return try await piBackend.searchOriginalVideo(title: title)
        }
        tabMonitor.companion.onOpenReference = { [weak tabMonitor] url in tabMonitor?.openChatLink(url) }
        tabMonitor.companion.onSnapshotReady = { [weak self] in self?.proactive.consider() }
        tabMonitor.companion.onVideoTimelineSettled = { [weak self] in self?.proactive.handleVideoTimelineSettled() }
        tabMonitor.companion.onVideoChaptersNeeded = { [weak self] in self?.considerVideoChapters() }
        tabMonitor.companion.onPageReloaded = { [weak self] in self?.proactive.handlePageReloaded() }
        tabMonitor.companion.onPolicyChange = { [weak self] in self?.proactive.cancel(); self?.piBackend.cancelVideoChapters() }
        tabMonitor.companion.onAutomaticReadRequested = { [weak self] in self?.tabMonitor.schedulePreparation(force: true) }
        tabMonitor.companion.onPerformanceResumeRequested = { [weak self] in self?.performance.resetProtection() }
        piBackend.onProactiveStatus = { [weak self] text in self?.tabMonitor.companion.setProactiveStatus(text) }
        piBackend.onProactiveReadinessChanged = { [weak self] in self?.proactive.consider() }
        piBackend.onVideoChaptersReadinessChanged = { [weak self] in self?.considerVideoChapters() }
        piBackend.onProactivePageChanged = { [weak self] scope in self?.proactive.handlePageChangedDuringIntro(scope: scope) ?? false }
        piBackend.onProactiveCommitted = { [weak self] scope in self?.proactive.handleIntroCommitted(scope: scope); self?.considerVideoChapters() }
        piBackend.onProactiveCancelled = { [weak self] scope, url in self?.proactive.handleIntroCancelled(scope: scope, url: url); self?.considerVideoChapters() }
        piBackend.onProactiveFailed = { [weak self] scope, url, code in self?.proactive.handleIntroFailed(scope: scope, url: url, code: code); self?.considerVideoChapters() }
        piBackend.onPreparedVideoChapters = { [weak self] chapters, timelineSummary, model, doc, scope in
            self?.tabMonitor.companion.applyAIVideoChapters(chapters, timelineSummary: timelineSummary, model: model, documentID: doc, scope: scope)
        }
        piBackend.onVideoChaptersFailed = { [weak self] scope, doc, _ in
            guard let self, scope == self.tabMonitor.companion.scopeID,
                  self.tabMonitor.companion.snapshot["documentId"] as? String == doc else { return }
            let lang = self.tabMonitor.companion.resolvedLanguage
            self.tabMonitor.companion.markVideoChaptersLoading(
                false,
                status: L10n.t("暂未能自动分区，可点“AI 自动分区”重试或直接总结。", "Auto chapters unavailable; retry or use Timeline Summary.", lang)
            )
        }
        piBackend.onPreparedVideoPrompts = { [weak self] plan, scope in
            guard let self, let id = plan["planId"] as? String, let doc = plan["documentId"] as? String,
                  let entries = plan["entries"] as? [[String: String]] else { return }
            Task { @MainActor in
                let lang = self.tabMonitor.companion.resolvedLanguage
                do {
                    let applied = try await self.tabMonitor.companion.applyVideoPrompts(planID: id, documentID: doc, entries: entries, scope: scope)
                    if applied && !entries.isEmpty {
                        self.tabMonitor.companion.setProactiveStatus(
                            self.tabMonitor.companion.videoDanmakuEnabled
                                ? L10n.t("✨ 已生成视频导读，并备好 \(entries.count) 条 AI 重点弹幕（到点自动飘出）。", "✨ Video overview ready with \(entries.count) AI danmaku notes.", lang)
                                : L10n.t("✨ 已生成视频导读，并备好 \(entries.count) 条视频重点提示。", "✨ Video overview ready with \(entries.count) timed notes.", lang)
                        )
                    } else if !applied {
                        self.tabMonitor.companion.setProactiveStatus(L10n.t("导读已生成，视频时间提示未更新。", "Overview ready; timeline notes not updated.", lang))
                    }
                } catch { self.tabMonitor.companion.setProactiveStatus(L10n.t("导读已生成，视频时间提示未更新。", "Overview ready; timeline notes not updated.", lang)) }
            }
        }
        piBackend.onPreparedPageHighlights = { [weak self] doc, items, scope in
            guard let self else { return }
            Task { @MainActor in
                let lang = self.tabMonitor.companion.resolvedLanguage
                if let count = try? await self.tabMonitor.companion.applyPageHighlights(documentID: doc, items: items, scope: scope), count > 0 {
                    self.tabMonitor.companion.setProactiveStatus(L10n.t("✨ 已生成导读，并在网页标出 \(count) 处重点。", "✨ Overview ready with \(count) highlights on the page.", lang))
                }
            }
        }
        piBackend.onPreparedSuggestedActions = { [weak self] doc, items, scope in
            self?.tabMonitor.companion.applyAISuggestedActions(items, documentID: doc, scope: scope)
        }
        piBackend.onConversationActivated = { [weak self] in self?.tabMonitor.resumeOperations(); self?.proactive.consider(settleSeconds: 0.4); self?.considerVideoChapters() }
        tabMonitor.workspace.onChange = { [weak self] scope in
            guard let self else { return }
            self.tabMonitor.pauseOperations()
            self.tabMonitor.companion.setScope(scope)
            self.piBackend.requestConversation(scope)
        }
        tabMonitor.workspace.onWorkspaceFolderChange = { [weak self] scope, folderPath in
            self?.piBackend.notifyWorkspaceFolderChanged(scope: scope, folderPath: folderPath)
        }

        tracker.onSafariTabHintChanged = { [weak self] in
            self?.tabMonitor.notifySafariHintChanged()
        }

        piBackend.onBridgeRequest = { [weak self] operation, args in
            guard let self else {
                return ["ok": false, "error": L10n.t("SafaPi 正在退出", "SafaPi is quitting", L10n.resolved())]
            }
            guard operation == "ping" || (self.piBackend.conversationScope == self.tabMonitor.workspace.scopeID
                && self.piBackend.displayedConversationScope == self.tabMonitor.workspace.scopeID) else {
                return ["ok": false, "error": L10n.t("来源会话不在当前浏览上下文，未读取或操作其他页面", "Source session is no longer active; skipped reading/acting on other pages", L10n.resolved())]
            }
            if operation == "analysis_context" {
                guard let nonce = args["nonce"] as? String, let stamp = self.piBackend.beginAnalysisAdmission(nonce: nonce) else {
                    return ["ok": false, "error": L10n.t("独立分析关闭，或当前提问尚未成为可分析的独立轮次", "Deep analysis is off or turn is not ready", L10n.resolved())]
                }
                defer { self.piBackend.discardAnalysisAdmission(nonce: nonce) }
                guard self.tabMonitor.companion.scopeID == stamp.origin.scope,
                      let source = await self.tabMonitor.companion.analysisSourceBinding(documentID: args["documentId"] as? String),
                      self.tabMonitor.companion.scopeID == stamp.origin.scope,
                      let data = self.piBackend.admitAnalysis(stamp: stamp, source: source) else { return ["ok": false, "error": L10n.t("轮次已变化或来源无法核实", "Turn changed or source unverified", L10n.resolved())] }
                return ["ok": true, "data": data]
            }
            if operation == "analysis_validate" {
                guard let nonce = args["nonce"] as? String, let scope = args["scope"] as? String, let turn = args["turnID"] as? String,
                      let source = self.piBackend.boundAnalysis(nonce: nonce, scope: scope, turnID: turn) else { return ["ok": true, "data": ["valid": false]] }
                let valid = await self.tabMonitor.companion.validateAnalysisSource(source)
                return ["ok": true, "data": ["valid": valid && self.piBackend.boundAnalysis(nonce: nonce, scope: scope, turnID: turn) != nil]]
            }
            if operation == "intro_context" || operation == "intro_validate" { return await self.proactive.handle(operation: operation, args: args) }
            if operation == "video_chapters_context" {
                guard let nonce = args["nonce"] as? String,
                      let scope = args["scope"] as? String,
                      self.piBackend.isIssuedVideoChaptersRequest(nonce, scope: scope),
                      let context = self.tabMonitor.companion.videoChaptersContext() else {
                    return ["ok": false, "error": L10n.t("视频章节上下文不可用或已取消", "Video chapter context unavailable or cancelled", L10n.resolved())]
                }
                return ["ok": true, "data": context]
            }
            if operation == "a2ui" {
                return self.piBackend.applyA2UIBridgeOperation(args, scope: self.piBackend.conversationScope)
            }
            if operation == "translate_batch_context" {
                guard let nonce = args["nonce"] as? String,
                      let scope = args["scope"] as? String,
                      let payload = self.piBackend.consumeTranslationBatchContext(nonce: nonce, scope: scope) else {
                    return ["ok": false, "error": L10n.t("翻译批次上下文不可用或已取消", "Translation batch context unavailable or cancelled", L10n.resolved())]
                }
                return ["ok": true, "data": payload]
            }
            if operation == "translate_page" {
                guard self.tabMonitor.permissionMode.allows(operation: "translate_page") else {
                    let lang = L10n.resolved()
                    return [
                        "ok": false,
                        "error": self.tabMonitor.permissionMode.denialMessage(for: "translate_page", language: lang),
                        "currentMode": self.tabMonitor.permissionMode.rawValue,
                        "requiredMode": AgentPermissionMode.requiredMode(for: "translate_page").rawValue
                    ]
                }
                return await self.pageTranslator.handleAgentTool(args: args)
            }
            if operation.hasPrefix("workspace_") {
                let scope = self.piBackend.conversationScope
                let rootPath = self.tabMonitor.workspace.archive.workspaceFolder(for: scope, ephemeral: self.preferences.piEphemeralSession)
                let lang = L10n.resolved()
                return await self.workspaceTools.handle(
                    operation: operation,
                    args: args,
                    scopeID: scope,
                    workspaceRootPath: rootPath,
                    permissionMode: self.tabMonitor.permissionMode,
                    language: lang,
                    requestConfirmation: { [weak self] title, message in
                        guard let self else { return false }
                        return await self.piBackend.requestHostConfirmation(title: title, message: message, scope: scope)
                    }
                )
            }
            return await self.tabMonitor.handleBridgeOperation(operation: operation, args: args)
        }

        panelController = CompanionPanelController(
            tracker: tracker,
            permissions: permissions,
            safariBridge: safariBridge,
            tabMonitor: tabMonitor,
            piBackend: piBackend,
            performance: performance,
            translator: pageTranslator,
            preferences: preferences
        )
        menuController?.onNewConversation = { [weak self] in
            self?.panelController.showAndDock(focusPanel: true)
            self?.panelController.startNewPiSession()
        }

        proactive.isVisible = { [weak self] in self?.panelController.isVisible ?? false }
        panelController.onBeforeNewSession = { [weak self] in self?.proactive.cancel(); self?.piBackend.cancelVideoChapters() }
        panelController.onAfterNewSession = { [weak self] in self?.proactive.consider(settleSeconds: 0.4); self?.considerVideoChapters() }
        panelController.onHide = { [weak self] in self?.proactive.cancel(); self?.piBackend.cancelVideoChapters() }
        panelController.onShow = { [weak self] in
            self?.proactive.consider()
            self?.considerVideoChapters()
            Task { @MainActor [weak self] in await self?.tabMonitor.claimPendingSelection() }
        }
        panelController.onPanelActivated = { [weak self] in
            self?.proactive.consider()
            self?.considerVideoChapters()
            Task { @MainActor [weak self] in await self?.tabMonitor.claimPendingSelection() }
        }
        tabMonitor.onPendingSelectionCaptured = { [weak self] attachment, action, rect in
            guard let self else { return }
            switch action {
            case .stage:
                self.panelController.presentation.stage(attachment)
                self.panelController.refreshPanelDisplayIfVisible()
            case .ask:
                self.panelController.presentation.stage(attachment)
                self.panelController.showAndDock(focusPanel: true)
                self.panelController.presentation.requestComposerFocus()
            case .translate:
                self.pageTranslator.translateSelection(attachment, rect: rect)
            }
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
        panelController.onUpdateToggleShortcut = { [weak self] shortcut in
            self?.hotkeyManager.register(toggleShortcut: shortcut) ?? false
        }
        panelController.onShortcutRecordingChanged = { [weak self] recording in
            if recording {
                self?.hotkeyManager.pauseToggleForRecording()
            } else {
                self?.hotkeyManager.resumeToggleAfterRecording()
            }
        }
        panelController.onToggleShortcutChanged = { [weak self] shortcut in
            self?.updateStatusItemTooltip(for: shortcut)
        }
        if !hotkeyManager.register(toggleShortcut: panelController.toggleShortcut) {
            _ = hotkeyManager.registerDefaultHotkey()
        }

        setupStatusItem()
        tracker.start()
        tabMonitor.start()
        performance.start(backend: piBackend, tabs: tabMonitor)

        // Show panel immediately on initial launch unless user intentionally hid it previously.
        if !panelController.isUserHidden || !permissions.isAccessibilityTrusted {
            panelController.showAndDock(focusPanel: !permissions.isAccessibilityTrusted)
        }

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
            button.toolTip = statusTooltip(for: panelController.toggleShortcut)
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    private func statusTooltip(for shortcut: GlobalShortcut) -> String {
        L10n.t("SafaPi（\(shortcut.displayString) 切换吸附面板）", "SafaPi (\(shortcut.displayString) Toggle Docked Panel)", L10n.resolved())
    }

    private func updateStatusItemTooltip(for shortcut: GlobalShortcut) {
        statusItem?.button?.toolTip = statusTooltip(for: shortcut)
    }

    private func refreshLanguageMenusIfNeeded() {
        let current = L10n.resolved()
        guard current != lastInstalledLanguage else { return }
        lastInstalledLanguage = current
        menuController?.install(language: current)
        if let panelController {
            updateStatusItemTooltip(for: panelController.toggleShortcut)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let lang = L10n.resolved()
        let shortcutText = panelController.toggleShortcut.displayString
        let toggleItem = NSMenuItem(
            title: panelController.isDockedEnabled
                ? L10n.t("隐藏伴随面板 (\(shortcutText))", "Hide Sidebar (\(shortcutText))", lang)
                : L10n.t("显示并吸附到 Safari (\(shortcutText))", "Show & Dock to Safari (\(shortcutText))", lang),
            action: #selector(handleTogglePanel),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let newChatItem = NSMenuItem(title: L10n.t("开启新对话 (⌘N)", "New Conversation (⌘N)", lang), action: #selector(handleNewConversation), keyEquivalent: "")
        newChatItem.target = self
        menu.addItem(newChatItem)

        let snapItem = NSMenuItem(title: L10n.t("立即吸附当前 Safari", "Re-dock beside Safari", lang), action: #selector(handleSnapNow), keyEquivalent: "")
        snapItem.target = self
        menu.addItem(snapItem)

        if panelController.hasSavedOriginalSafariFrame {
            let restoreItem = NSMenuItem(title: L10n.t("恢复 Safari 原宽", "Restore Safari Width", lang), action: #selector(handleRestoreSafari), keyEquivalent: "")
            restoreItem.target = self
            menu.addItem(restoreItem)
        }

        menu.addItem(.separator())

        let autoAttachItem = NSMenuItem(title: L10n.t("切回 Safari 自动吸附", "Auto-Show with Safari", lang), action: #selector(handleToggleAutoAttach), keyEquivalent: "")
        autoAttachItem.target = self
        autoAttachItem.state = panelController.autoAttachWhenSafariActivates ? .on : .off
        menu.addItem(autoAttachItem)

        let autoShrinkItem = NSMenuItem(title: L10n.t("自动缩窄 Safari 腾出空间", "Auto-Resize Safari", lang), action: #selector(handleToggleAutoShrink), keyEquivalent: "")
        autoShrinkItem.target = self
        autoShrinkItem.state = panelController.autoShrinkSafari ? .on : .off
        menu.addItem(autoShrinkItem)

        let pinItem = NSMenuItem(title: L10n.t("置顶图钉", "Pin on Top", lang), action: #selector(handleTogglePin), keyEquivalent: "")
        pinItem.target = self
        pinItem.state = panelController.isPinnedOnTop ? .on : .off
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let piStatusItem = NSMenuItem(
            title: "\(piBackend.activeBackend.shortName): \(piBackend.connectionState.label(for: lang)) (\(piBackend.currentDisplayModelName(for: lang)))",
            action: nil,
            keyEquivalent: ""
        )
        piStatusItem.isEnabled = false
        menu.addItem(piStatusItem)

        if piBackend.connectionState != .stopped {
            let stopPiItem = NSMenuItem(title: L10n.t("停止 \(piBackend.activeBackend.shortName) 后台进程", "Stop \(piBackend.activeBackend.shortName) Process", lang), action: #selector(handleStopPi), keyEquivalent: "")
            stopPiItem.target = self
            menu.addItem(stopPiItem)
        }

        if let mem = MemoryMetrics.currentProcess() {
            let memItem = NSMenuItem(title: L10n.t("SafaPi 物理内存：\(mem.formattedPhysicalFootprint)", "SafaPi Memory: \(mem.formattedPhysicalFootprint)", lang), action: nil, keyEquivalent: "")
            memItem.isEnabled = false
            menu.addItem(memItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.t("退出 SafaPi", "Quit SafaPi", lang), action: #selector(handleQuit), keyEquivalent: "q")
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

    private func considerVideoChapters() {
        guard let panelController, panelController.isVisible,
              !tabMonitor.workspace.isViewingHistoricalOverride,
              tabMonitor.automaticReadingPermitted,
              tabMonitor.companion.canRequestAutoChapters,
              let tab = tabMonitor.registry.activeTab,
              let doc = tabMonitor.companion.snapshot["documentId"] as? String, !doc.isEmpty,
              piBackend.connectionState == .ready,
              piBackend.nativeScopeBound,
              !piBackend.isSwitchingConversation,
              !piBackend.transcript.isStreaming,
              piBackend.videoChaptersNonce == nil else { return }
        let scope = tabMonitor.companion.scopeID
        guard scope == piBackend.conversationScope else { return }
        let lang = tabMonitor.companion.resolvedLanguage
        tabMonitor.companion.markVideoChaptersLoading(
            true,
            status: L10n.t("正在自动划分视频章节…", "Auto-detecting video chapters…", lang)
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            let started = await self.piBackend.prepareVideoChapters(scope: scope, documentID: doc, url: tab.url)
            if !started {
                self.tabMonitor.companion.clearVideoChaptersAttemptIfNotLoaded()
            }
        }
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
            error.pointee = L10n.t("没有可加入 SafaPi 的选中文字", "No selected text to add to SafaPi", L10n.resolved()) as NSString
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
    func install(language: ResolvedAppLanguage = L10n.resolved()) {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: L10n.t("退出 SafaPi", "Quit SafaPi", language), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: L10n.t("对话", "Chat", language))
        let newChatItem = NSMenuItem(title: L10n.t("开启新对话", "New Conversation", language), action: #selector(startNewConversation), keyEquivalent: "n")
        newChatItem.target = self
        newChatItem.keyEquivalentModifierMask = .command
        fileMenu.addItem(newChatItem)
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L10n.t("编辑", "Edit", language))
        editMenu.addItem(NSMenuItem(title: L10n.t("撤销", "Undo", language), action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: L10n.t("重做", "Redo", language), action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: L10n.t("剪切", "Cut", language), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: L10n.t("拷贝", "Copy", language), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: L10n.t("粘贴", "Paste", language), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: L10n.t("全选", "Select All", language), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.t("显示", "View", language))
        for (title, key, action) in [
            (L10n.t("放大聊天文字", "Increase Chat Font", language), "+", #selector(increaseChatFont)),
            (L10n.t("放大聊天文字（等号键）", "Increase Chat Font (=)", language), "=", #selector(increaseChatFont)),
            (L10n.t("缩小聊天文字", "Decrease Chat Font", language), "-", #selector(decreaseChatFont)),
            (L10n.t("恢复默认字号", "Reset Chat Font", language), "0", #selector(resetChatFont)),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self; item.keyEquivalentModifierMask = .command
            viewMenu.addItem(item)
        }
        viewItem.submenu = viewMenu; mainMenu.addItem(viewItem)

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: L10n.t("窗口", "Window", language))
        windowMenu.addItem(NSMenuItem(title: L10n.t("关闭窗口", "Close Window", language), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}
