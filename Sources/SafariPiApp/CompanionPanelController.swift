import AppKit
import Combine
import Foundation
import SafariPiCore
import SwiftUI

final class CompanionPanel: NSPanel {
    var onCancelOperation: (() -> Bool)?
    var onUserMouseDown: (() -> Void)?
    override func sendEvent(_ event: NSEvent) {
        if event.windowNumber == windowNumber,
           event.type == .leftMouseDown || event.type == .rightMouseDown {
            onUserMouseDown?()
        }
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) {
        // NSPanel defaults Escape to performClose(_:); dismiss open titlebar popovers without closing the sidebar.
        _ = onCancelOperation?()
    }
}

@MainActor
final class CompanionPanelController: NSObject, ObservableObject, NSWindowDelegate {
    var onHide: (() -> Void)?
    var onShow: (() -> Void)?
    var onPanelActivated: (() -> Void)?
    var onBeforeNewSession: (() -> Void)?
    var onAfterNewSession: (() -> Void)?
    var onUpdateToggleShortcut: ((GlobalShortcut) -> Bool)?
    var onShortcutRecordingChanged: ((Bool) -> Void)?
    var onToggleShortcutChanged: ((GlobalShortcut) -> Void)?
    var isVisible: Bool { panel.isVisible }
    @Published private(set) var toggleShortcut: GlobalShortcut
    @Published private(set) var isUserHidden: Bool
    @Published var isDockedEnabled: Bool {
        didSet {
            if !isDockedEnabled {
                onHide?()
                if restoreSafariOnClose { restoreSavedSafariFrameIfNeeded() }
                panel.orderOut(nil)
            } else {
                syncLayoutAndPresentation(forceActivateIfNoSafari: false)
            }
        }
    }
    @Published var autoAttachWhenSafariActivates: Bool {
        didSet {
            preferences.autoAttachWhenSafariActivates = autoAttachWhenSafariActivates
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }
    }
    @Published var automaticPanelWidth: Bool {
        didSet { preferences.automaticPanelWidth = automaticPanelWidth; syncLayoutAndPresentation(forceActivateIfNoSafari: false) }
    }
    @Published var autoShrinkSafari: Bool {
        didSet {
            preferences.autoShrinkSafari = autoShrinkSafari
            dockingConfig.autoShrinkSafari = autoShrinkSafari
            lastSettledSafariAdjustment = nil
            if !autoShrinkSafari {
                restoreSavedSafariFrameIfNeeded()
            }
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }
    }
    @Published var autoSplitMaximize: Bool {
        didSet {
            preferences.autoSplitMaximize = autoSplitMaximize
            dockingConfig.autoSplitMaximize = autoSplitMaximize
            lastSettledSafariAdjustment = nil
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }
    }
    @Published var restoreSafariOnClose: Bool {
        didSet { preferences.restoreSafariOnClose = restoreSafariOnClose }
    }
    @Published var isPinnedOnTop: Bool = false {
        didSet {
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
            if isPinnedOnTop && panel.isVisible && !panel.isKeyWindow {
                panel.orderFrontRegardless()
            }
        }
    }
    @Published var dockEdge: DockEdge {
        didSet {
            preferences.dockEdge = dockEdge
            dockingConfig.edge = dockEdge
            lastSettledSafariAdjustment = nil
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }
    }
    @Published private(set) var currentPlacementMode: DockPlacementMode = .sideBySide
    @Published private(set) var hasSavedOriginalSafariFrame: Bool = false
    @Published private(set) var isOverlappingSafariWarning: Bool = false
    @Published private(set) var isSafariInFullScreen: Bool = false

    let tracker: SafariWindowTracker
    let permissions: PermissionsManager
    let safariBridge: AppleEventsSafariBridge
    let tabMonitor: SafariTabMonitor
    let piBackend: PiRpcClient
    let performance: PerformanceMonitor
    let translator: PageTranslationController?
    let presentation = CompanionPresentation()
    private let preferences: CompanionPreferences
    private let defaults: UserDefaults

    private(set) var dockingConfig: DockingConfig
    private let panel: CompanionPanel
    var fixturePanel: CompanionPanel { panel }
    func applyFixtureFrame(_ frame: CGRect) { applyPanelFrameProgrammatically(frame) }
    private var savedOriginalFrames = SafariWindowFrameStore<SafariWindowTarget>()
    private var lastSettledSafariAdjustment: (target: SafariWindowTarget, requested: CGRect, settled: CGRect)? = nil
    private let requestSafariForward: () -> Bool
    private var isRequestingSafariForward = false
    private var isApplyingProgrammaticPanelFrame: Bool = false
    private var lastLiveResizeSyncAt: Date = .distantPast
    private var fullScreenExitRetryTask: Task<Void, Never>?
    private var autoAttachArmed = true
    private var allowStandaloneWithoutSafariWindow = false
    private var cancellables: Set<AnyCancellable> = []

    init(
        tracker: SafariWindowTracker,
        permissions: PermissionsManager,
        safariBridge: AppleEventsSafariBridge,
        tabMonitor: SafariTabMonitor,
        piBackend: PiRpcClient,
        performance: PerformanceMonitor,
        translator: PageTranslationController? = nil,
        preferences: CompanionPreferences = CompanionPreferences(),
        defaults: UserDefaults = .standard,
        bringSafariForward: (() -> Bool)? = nil
    ) {
        self.tracker = tracker
        self.permissions = permissions
        self.safariBridge = safariBridge
        self.tabMonitor = tabMonitor
        self.piBackend = piBackend
        self.performance = performance
        self.translator = translator
        self.preferences = preferences
        self.defaults = defaults
        self.requestSafariForward = bringSafariForward ?? { [weak tracker] in
            tracker?.raiseTrackedWindowForUserInteraction() ?? false
        }

        let savedEdge = preferences.dockEdge
        let savedAutoShrink = preferences.autoShrinkSafari
        let savedAutoSplitMax = preferences.autoSplitMaximize
        let savedWidth = preferences.preferredPanelWidth
        let savedHidden = preferences.isUserHidden

        self.toggleShortcut = preferences.togglePanelShortcut
        self.isUserHidden = savedHidden
        self.autoAttachArmed = !savedHidden
        self._isDockedEnabled = Published(initialValue: !savedHidden)
        self.autoAttachWhenSafariActivates = preferences.autoAttachWhenSafariActivates
        self.automaticPanelWidth = preferences.automaticPanelWidth
        self.autoShrinkSafari = savedAutoShrink
        self.autoSplitMaximize = savedAutoSplitMax
        self.restoreSafariOnClose = preferences.restoreSafariOnClose
        self.dockEdge = savedEdge
        self.dockingConfig = DockingConfig(
            edge: savedEdge,
            preferredPanelWidth: preferences.automaticPanelWidth ? SidebarSizing.recommendedWidth(screenWidth: NSScreen.main?.visibleFrame.width ?? 1920) : min(max(savedWidth, 360), 820),
            minPanelWidth: 360, maxPanelWidth: 820,
            autoShrinkSafari: savedAutoShrink,
            autoSplitMaximize: savedAutoSplitMax
        )

        let initialRect = NSRect(x: 900, y: 120, width: self.dockingConfig.preferredPanelWidth, height: 760)
        self.panel = CompanionPanel(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        super.init()

        configurePanel()
        piBackend.$connectionState
            .combineLatest(piBackend.$isSwitchingConversation, piBackend.$conversationError)
            .sink { [weak self] _, switching, error in
                guard let self else { return }
                self.presentation.canStartNewConversation = !switching || error != nil
                if switching && error == nil { self.presentation.closePopovers() }
            }.store(in: &cancellables)

        tracker.onStateChanged = { [weak self] in
            guard let self else { return }
            // Closing our panel commonly hands focus straight back to Safari;
            // do not interpret that same handoff as a request to reopen it, and respect persistent hide.
            if self.tracker.frontmostApp == .other && !self.isUserHidden { self.autoAttachArmed = true }
            self.syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }

        tracker.onUserResizedSafari = { [weak self] newSafariFrame in
            self?.handleUserResizedSafari(newSafariFrame)
        }

        permissions.$isAccessibilityTrusted
            .dropFirst()
            .sink { [weak self] trusted in
                guard let self, trusted else { return }
                self.tracker.reattachIfTrusted()
                self.syncLayoutAndPresentation(forceActivateIfNoSafari: false)
            }
            .store(in: &cancellables)
    }

    private func configurePanel() {
        isApplyingProgrammaticPanelFrame = true
        defer { isApplyingProgrammaticPanelFrame = false }
        panel.delegate = self
        panel.onUserMouseDown = { [weak self] in
            guard let self else { return }
            if !(self.isPinnedOnTop && self.tracker.frontmostApp != .safari) {
                self.bringSafariForwardForUserInteraction()
            }
        }
        panel.onCancelOperation = { [weak self] in
            guard let self else { return false }
            let hadPopover = self.presentation.showsTabs || self.presentation.showsSettings
            self.presentation.closePopovers()
            return hadPopover
        }
        panel.title = "SafaPi"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.acceptsMouseMovedEvents = true
        panel.minSize = NSSize(width: dockingConfig.minPanelWidth, height: 420)
        panel.maxSize = NSSize(width: dockingConfig.maxPanelWidth, height: 2400)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.animationBehavior = .none

        let rootView = CompanionView(
            controller: self,
            tracker: tracker,
            permissions: permissions,
            safariBridge: safariBridge,
            tabMonitor: tabMonitor,
            piBackend: piBackend,
            translator: translator,
            presentation: presentation
        ).defaultAppStorage(defaults)
        let initialSize = panel.frame.size
        panel.contentViewController = NSHostingController(rootView: rootView)
        CompactTitlebar.install(on: panel,
            identity: CompanionTitlebarIdentity(controller: self, tracker: tracker, permissions: permissions).defaultAppStorage(defaults),
            actions: CompanionTitlebarActions(controller: self, tracker: tracker, presentation: presentation,
                snap: { [weak self] in self?.snapNow() },
                newConversation: { [weak self] in self?.startNewPiSession() },
                tabs: SafariTabsView(safariBridge: safariBridge, tabMonitor: tabMonitor, permissions: permissions, piBackend: piBackend, onAttachAndClose: { [weak self] attachment in
                    self?.presentation.stage(attachment); self?.presentation.showsTabs = false
                }).frame(width: 360, height: 440).defaultAppStorage(defaults),
                settings: CompanionSettingsView(controller: self, tracker: tracker, tabMonitor: tabMonitor, piBackend: piBackend, translator: translator).frame(width: 340, height: 480).defaultAppStorage(defaults)).defaultAppStorage(defaults))
        // Hosting controller assignment can shrink the hidden panel to SwiftUI's minWidth; restore target size before first show.
        var restored = panel.frame
        restored.size = initialSize
        panel.setFrame(restored, display: false, animate: false)
    }

    @discardableResult
    func updateToggleShortcut(_ shortcut: GlobalShortcut) -> Bool {
        guard shortcut.isValid else { return false }
        if let handler = onUpdateToggleShortcut, !handler(shortcut) {
            return false
        }
        preferences.togglePanelShortcut = shortcut
        toggleShortcut = shortcut
        onToggleShortcutChanged?(shortcut)
        return true
    }

    @discardableResult
    func resetToggleShortcut() -> Bool {
        updateToggleShortcut(.defaultToggle)
    }

    func setShortcutRecording(_ recording: Bool) {
        onShortcutRecordingChanged?(recording)
    }

    func toggleFromUserTrigger() {
        permissions.refresh()
        if panel.isVisible && isDockedEnabled {
            hideAndOptionallyRestore()
        } else {
            showAndDock(focusPanel: true)
        }
    }

    func showAndDock(focusPanel: Bool) {
        if !focusPanel && isUserHidden { return }
        if focusPanel {
            isUserHidden = false
            preferences.isUserHidden = false
        }
        autoAttachArmed = true
        permissions.refresh()
        isDockedEnabled = true
        tracker.reattachIfTrusted(forUserInteraction: focusPanel)

        if tracker.trackedWindow != nil {
            allowStandaloneWithoutSafariWindow = false
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
            if focusPanel {
                bringSafariForwardForUserInteraction()
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
        } else if focusPanel || !permissions.isAccessibilityTrusted {
            // Standalone fallback when explicitly opened or awaiting permissions before Safari starts.
            allowStandaloneWithoutSafariWindow = true
            positionFallbackSplitEdge()
            if focusPanel { bringSafariForwardForUserInteraction() }
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            allowStandaloneWithoutSafariWindow = false
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }
        if panel.isVisible { onShow?() }
    }

    /// Used by actual panel mouse-down and explicit show/reopen only, not key-window,
    /// AX, metadata, layout or application-activation callbacks. No activation loop.
    func bringSafariForwardForUserInteraction() {
        guard !isRequestingSafariForward else { return }
        isRequestingSafariForward = true
        defer { isRequestingSafariForward = false }
        if requestSafariForward() { panel.orderFrontRegardless() }
    }

    func hideAndOptionallyRestore() {
        onHide?()
        isUserHidden = true
        preferences.isUserHidden = true
        autoAttachArmed = false
        allowStandaloneWithoutSafariWindow = false
        isDockedEnabled = false
        presentation.closePopovers()
        panel.orderOut(nil)
    }

    func snapNow() {
        isUserHidden = false
        preferences.isUserHidden = false
        autoAttachArmed = true
        lastSettledSafariAdjustment = nil
        if !isDockedEnabled { isDockedEnabled = true }
        permissions.refresh()
        tracker.reattachIfTrusted()
        syncLayoutAndPresentation(forceActivateIfNoSafari: true)
    }

    func refreshPanelDisplayIfVisible() {
        guard panel.isVisible else { return }
        panel.contentView?.needsLayout = true
        panel.contentView?.needsDisplay = true
        panel.displayIfNeeded()
    }

    func exitSafariFullScreenAndSplit() {
        if tracker.exitFullScreenIfNeeded() {
            scheduleFullScreenExitRetry()
        } else {
            snapNow()
        }
    }

    func startNewPiSession() {
        if piBackend.connectionState == .ready && piBackend.mayChangeNativeConfiguration
            && piBackend.displayedConversationScope == piBackend.conversationScope
            && !ConversationArchive.hasSubstantiveMessages(piBackend.displayedTranscript) {
            onBeforeNewSession?()
            tabMonitor.companion.resetProactiveAttemptForCurrentPage()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.piBackend.newSession()
                self.tabMonitor.schedulePreparation(force: true)
                self.onAfterNewSession?()
            }
        } else {
            tabMonitor.workspace.startNewConversation(registry: tabMonitor.registry)
        }
    }

    func restoreSavedSafariFrameIfNeeded() {
        lastSettledSafariAdjustment = nil
        savedOriginalFrames.restore { target, frame in
            tracker.isDefinitelyClosed(target) || tracker.setSafariFrame(frame, for: target)
        }
        hasSavedOriginalSafariFrame = !savedOriginalFrames.isEmpty
    }

    func syncLayoutAndPresentation(forceActivateIfNoSafari: Bool) {
        let allowAutoAttach = !isUserHidden && autoAttachArmed && autoAttachWhenSafariActivates
        // Auto-attach is a transition, not a visibility condition that expires as
        // soon as clicking our panel deactivates Safari.
        if !isDockedEnabled && allowAutoAttach && tracker.frontmostApp == .safari {
            isDockedEnabled = true
            return
        }
        if tracker.trackedWindow != nil {
            allowStandaloneWithoutSafariWindow = false
        } else if forceActivateIfNoSafari {
            allowStandaloneWithoutSafariWindow = true
        }
        let (displays, _) = SafariWindowTracker.currentDisplays()
        let mayAdjustSafari = !tracker.isSafariHidden
            && (tracker.frontmostApp == .safari || tracker.frontmostApp == .safariPi)
        var placementMode = currentPlacementMode
        var overlapDetected = false
        var fullScreenDetected = false

        if let safariWin = tracker.trackedWindow, !safariWin.isMinimized {
            fullScreenDetected = safariWin.isFullScreen
            let shouldShowOrAttach = isDockedEnabled
                || (allowAutoAttach && tracker.frontmostApp == .safari)

            if mayAdjustSafari && safariWin.isFullScreen && shouldShowOrAttach && autoSplitMaximize && autoShrinkSafari {
                if tracker.exitFullScreenIfNeeded() {
                    scheduleFullScreenExitRetry()
                }
            }

            if automaticPanelWidth, let display = DockingGeometry.targetDisplay(for: safariWin.appKitFrame, displays: displays) {
                dockingConfig.preferredPanelWidth = SidebarSizing.recommendedWidth(screenWidth: display.visibleFrame.width)
            }
            let plan = DockingGeometry.computeLayout(
                safariFrame: safariWin.appKitFrame,
                isFullScreen: safariWin.isFullScreen,
                displays: displays,
                config: dockingConfig
            )
            placementMode = plan.mode
            currentPlacementMode = plan.mode

            if shouldShowOrAttach {
                if mayAdjustSafari, let adjustedSafari = plan.adjustedSafariFrame,
                   DockingGeometry.shouldApplyFrame(current: safariWin.appKitFrame, target: adjustedSafari,
                       tolerance: dockingConfig.movementTolerance),
                   let target = tracker.capturedTarget(),
                   !isAlreadySettledSafariAdjustment(target: target, requested: adjustedSafari, current: safariWin.appKitFrame),
                   saveOriginalFrameIfNeeded(target: target, frame: safariWin.appKitFrame) {
                    // Refusal stays a refusal. A delayed front-window AppleEvent
                    // could otherwise resize B using A's layout after a switch.
                    _ = tracker.setSafariFrame(adjustedSafari, for: target)
                    let settled = tracker.trackedWindow?.appKitFrame ?? safariWin.appKitFrame
                    lastSettledSafariAdjustment = (target, adjustedSafari, settled)
                }

                if DockingGeometry.shouldApplyFrame(
                    current: panel.frame,
                    target: plan.panelFrame,
                    tolerance: dockingConfig.movementTolerance
                ) {
                    applyPanelFrameProgrammatically(plan.panelFrame)
                }

                let currentSafariFrame = tracker.trackedWindow?.appKitFrame ?? safariWin.appKitFrame
                overlapDetected = DockingGeometry.framesOverlap(currentSafariFrame, plan.panelFrame)
            }
        } else {
            overlapDetected = false
            fullScreenDetected = false
        }

        if isOverlappingSafariWarning != overlapDetected {
            isOverlappingSafariWarning = overlapDetected
        }
        if isSafariInFullScreen != fullScreenDetected {
            isSafariInFullScreen = fullScreenDetected
        }

        let input = DockingStateInput(
            isPanelEnabled: isDockedEnabled,
            autoAttachWhenSafariActivates: !isUserHidden && autoAttachArmed && autoAttachWhenSafariActivates,
            isPinnedOnTop: isPinnedOnTop,
            frontmostApp: (panel.isKeyWindow || NSApp.isActive) ? .safariPi : tracker.frontmostApp,
            isSafariRunning: tracker.isSafariRunning,
            isSafariHidden: tracker.isSafariHidden,
            hasTrackedSafariWindow: tracker.trackedWindow != nil,
            isTrackedWindowMinimized: tracker.trackedWindow?.isMinimized ?? false,
            placementMode: placementMode,
            allowStandaloneWithoutSafariWindow: allowStandaloneWithoutSafariWindow
        )

        let presentation = DockingStateMachine.evaluate(input)
        applyPresentation(
            presentation,
            safariWindowNumber: tracker.trackedWindow?.cgWindowNumber,
            forceActivateIfNoSafari: forceActivateIfNoSafari
        )
    }

    private func isAlreadySettledSafariAdjustment(target: SafariWindowTarget, requested: CGRect, current: CGRect) -> Bool {
        guard let last = lastSettledSafariAdjustment, last.target == target else { return false }
        return !DockingGeometry.shouldApplyFrame(current: last.requested, target: requested, tolerance: dockingConfig.movementTolerance)
            && !DockingGeometry.shouldApplyFrame(current: current, target: last.settled, tolerance: dockingConfig.movementTolerance)
    }

    private func saveOriginalFrameIfNeeded(target: SafariWindowTarget, frame: CGRect) -> Bool {
        savedOriginalFrames.discard { tracker.isDefinitelyClosed($0) }
        let saved = savedOriginalFrames.remember(frame, for: target)
        hasSavedOriginalSafariFrame = !savedOriginalFrames.isEmpty
        return saved
    }

    private func scheduleFullScreenExitRetry() {
        fullScreenExitRetryTask?.cancel()
        fullScreenExitRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self else { return }
            self.tracker.refreshTrackedWindow(notify: true)
        }
    }

    private func handleUserResizedSafari(_ newSafariFrame: CGRect) {
        guard tracker.frontmostApp == .safari,
              autoSplitMaximize,
              autoShrinkSafari,
              isDockedEnabled,
              !(tracker.trackedWindow?.isFullScreen ?? false) else {
            return
        }
        let (displays, _) = SafariWindowTracker.currentDisplays()
        guard let display = DockingGeometry.targetDisplay(for: newSafariFrame, displays: displays) else {
            return
        }
        let visible = display.visibleFrame
        let rawPanelWidth = dockEdge == .right
            ? (visible.maxX - newSafariFrame.maxX - dockingConfig.gap)
            : (newSafariFrame.minX - visible.minX - dockingConfig.gap)

        guard rawPanelWidth >= dockingConfig.minPanelWidth - 20 else { return }
        let clamped = min(max(rawPanelWidth, dockingConfig.minPanelWidth), dockingConfig.maxPanelWidth)
        if abs(clamped - dockingConfig.preferredPanelWidth) > 4 {
            dockingConfig.preferredPanelWidth = clamped
            preferences.preferredPanelWidth = clamped
            automaticPanelWidth = false
            syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        }
    }

    private func applyPresentation(
        _ presentation: PanelPresentation,
        safariWindowNumber: Int?,
        forceActivateIfNoSafari: Bool
    ) {
        let wasVisible = panel.isVisible
        defer { if !wasVisible && panel.isVisible { onShow?() }; if wasVisible && !panel.isVisible { onHide?() } }
        let targetBehavior: NSWindow.CollectionBehavior = isPinnedOnTop
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.moveToActiveSpace, .fullScreenAuxiliary]
        if panel.collectionBehavior != targetBehavior {
            panel.collectionBehavior = targetBehavior
        }
        panel.level = presentation.windowLevel == .floating ? .floating : .normal

        if !presentation.isVisible {
            if forceActivateIfNoSafari && isDockedEnabled {
                positionFallbackSplitEdge()
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            } else if panel.isVisible {
                self.presentation.closePopovers()
                panel.orderOut(nil)
            }
            return
        }

        switch presentation.orderAction {
        case .orderOut:
            if panel.isVisible {
                self.presentation.closePopovers()
                panel.orderOut(nil)
            }
        case .makeKeyAndFront:
            // Do not re-key on every AX notification: it interrupts the composer
            // and popovers during an app-activation handoff.
            if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
        case .orderAboveSafari:
            // Cross-process relative window ordering can move an NSPanel back
            // to Safari's old Space. Front without activating or stealing focus.
            if !panel.isKeyWindow { panel.orderFrontRegardless() }
        case .none:
            break
        }
    }

    private func applyPanelFrameProgrammatically(_ targetFrame: CGRect) {
        isApplyingProgrammaticPanelFrame = true
        panel.setFrame(targetFrame, display: true, animate: false)
        isApplyingProgrammaticPanelFrame = false
    }

    private func positionFallbackSplitEdge() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let width = min(dockingConfig.preferredPanelWidth, max(dockingConfig.minPanelWidth, visible.width - 40))
        let x = dockEdge == .right ? (visible.maxX - width) : visible.minX
        applyPanelFrameProgrammatically(CGRect(x: x, y: visible.minY, width: width, height: visible.height).integral)
    }

    // MARK: - NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        guard !isApplyingProgrammaticPanelFrame, panel.isVisible else { return }
        if panel.inLiveResize {
            let now = Date()
            guard now.timeIntervalSince(lastLiveResizeSyncAt) >= 0.05 else { return }
            lastLiveResizeSyncAt = now
            applyLivePanelResizeToSafari()
            return
        }
        commitPanelWidthChange()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard !isApplyingProgrammaticPanelFrame, panel.isVisible else { return }
        commitPanelWidthChange(force: true)
    }

    private func applyLivePanelResizeToSafari() {
        let clampedWidth = min(
            max(panel.frame.width, dockingConfig.minPanelWidth),
            dockingConfig.maxPanelWidth
        )
        guard abs(clampedWidth - dockingConfig.preferredPanelWidth) > 1 else { return }
        dockingConfig.preferredPanelWidth = clampedWidth
        automaticPanelWidth = false

        guard let safariWin = tracker.trackedWindow,
              !safariWin.isMinimized,
              !safariWin.isFullScreen,
              autoShrinkSafari,
              let target = tracker.capturedTarget() else { return }
        let (displays, _) = SafariWindowTracker.currentDisplays()
        let plan = DockingGeometry.computeLayout(
            safariFrame: safariWin.appKitFrame,
            isFullScreen: safariWin.isFullScreen,
            displays: displays,
            config: dockingConfig
        )
        if let adjustedSafari = plan.adjustedSafariFrame,
           DockingGeometry.shouldApplyFrame(current: safariWin.appKitFrame, target: adjustedSafari, tolerance: 2),
           saveOriginalFrameIfNeeded(target: target, frame: safariWin.appKitFrame) {
            tracker.setSafariFrameLive(adjustedSafari, for: target)
        }
    }

    private func commitPanelWidthChange(force: Bool = false) {
        let newWidth = panel.frame.width
        if force || abs(newWidth - dockingConfig.preferredPanelWidth) > 2 {
            let clampedWidth = min(
                max(newWidth, dockingConfig.minPanelWidth),
                dockingConfig.maxPanelWidth
            )
            dockingConfig.preferredPanelWidth = clampedWidth
            preferences.preferredPanelWidth = clampedWidth
            automaticPanelWidth = false
            if tracker.trackedWindow != nil {
                syncLayoutAndPresentation(forceActivateIfNoSafari: false)
            } else {
                positionFallbackSplitEdge()
            }
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onPanelActivated?()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideAndOptionallyRestore()
        return false
    }
}
