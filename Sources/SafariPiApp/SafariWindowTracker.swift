import AppKit
import ApplicationServices
import Combine
import Foundation
import SafariPiCore

struct TrackedSafariWindow: Equatable {
    let cgWindowNumber: Int?
    let title: String
    /// Window frame in AppKit bottom-left screen coordinates.
    let appKitFrame: CGRect
    let isMinimized: Bool
    let isFullScreen: Bool
}

struct SafariWindowTarget: Equatable {
    let window: AXUIElement
    let pid: pid_t
    let processEpoch: UUID
}

struct SafariWindowReadStamp: Equatable {
    let generation: UUID
    let groupName: String?
    let locked: Bool
    let focusedWindow: AXUIElement?
}

@MainActor
final class SafariWindowTracker: ObservableObject {
    static let safariBundleID = "com.apple.Safari"

    @Published private(set) var isSafariRunning: Bool = false
    @Published private(set) var isSafariHidden: Bool = false
    @Published private(set) var frontmostApp: FrontmostApp = .other
    func applyFixtureFrontmostApp(_ app: FrontmostApp) { frontmostApp = app; onStateChanged?() }
    @Published private(set) var trackedWindow: TrackedSafariWindow?
    @Published private(set) var activeTabGroupName: String?
    @Published var isLockedToCurrentWindow: Bool = false {
        didSet {
            guard !updatingLock, oldValue != isLockedToCurrentWindow else { return }
            contextGeneration = UUID()
            if !isLockedToCurrentWindow { lockedAXWindow = nil }
            else if lockedAXWindow == nil { lockedAXWindow = currentAXWindow }
            refreshTrackedWindow()
            onSafariTabHintChanged?()
        }
    }

    var onStateChanged: (() -> Void)?
    var onSafariTabHintChanged: (() -> Void)?
    var onUserResizedSafari: ((CGRect) -> Void)?

    var readStamp: SafariWindowReadStamp {
        SafariWindowReadStamp(generation: contextGeneration, groupName: activeTabGroupName,
            locked: isLockedToCurrentWindow,
            focusedWindow: safariAXApp.flatMap { Self.readElementAttribute($0, kAXFocusedWindowAttribute as CFString) })
    }
    var mayReadLockedWindow: Bool {
        guard isLockedToCurrentWindow else { return true }
        guard targetAvailable, let locked = lockedAXWindow, let app = safariAXApp,
              Self.readBoolAttribute(locked, kAXMinimizedAttribute as CFString) == false else { return false }
        // Native current-window reads must not substitute B while the panel is locked to A.
        return Self.readElementAttribute(app, kAXFocusedWindowAttribute as CFString) == locked
    }
    private var contextGeneration = UUID()
    private var processEpoch = UUID()
    private var safariLaunchDate: Date?
    private var updatingLock = false
    private var targetAvailable = false
    private var safariPID: pid_t?
    private var safariAXApp: AXUIElement?
    private var currentAXWindow: AXUIElement?
    private var lockedAXWindow: AXUIElement?
    private var axObserver: AXObserver?
    private var observedDestroyedWindow: AXUIElement?
    private var selectionTargets: [AXUIElement] = []
    private var selectionWindow: AXUIElement?
    private var selectionCheckedAt = Date.distantPast
    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenObserver: NSObjectProtocol?
    private var suppressUntil: Date = .distantPast
    private var suppressedAXWindow: AXUIElement?
    private var lastFullScreenExitAttempt: Date = .distantPast
    private var lastRaisedWindow: AXUIElement?
    private var lastRaisedAt: Date = .distantPast
    private var cachedTabGroupWindow: AXUIElement?
    private var cachedTabGroupCheckedAt: Date = .distantPast
    private var cachedTabGroupName: String?
    private var cachedWindowNumberFrame: CGRect?
    private var cachedWindowNumberPID: pid_t?
    private var cachedWindowNumber: Int?

    func start() {
        installWorkspaceObservers()
        syncRunningSafariAndAttach()
    }

    func stop() {
        detachAXObserver()
        let nc = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            nc.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    func reattachIfTrusted(forUserInteraction: Bool = false) {
        syncRunningSafariAndAttach(allowFollow: forUserInteraction, forceTabGroupRefresh: true)
    }

    private func updateCurrentWindow(_ window: AXUIElement?) {
        let old = targetAvailable ? currentAXWindow : nil
        if old != window {
            contextGeneration = UUID()
            lastRaisedWindow = nil
            lastRaisedAt = .distantPast
        }
        if observedDestroyedWindow != window {
            if let prev = observedDestroyedWindow, let observer = axObserver {
                _ = AXObserverRemoveNotification(observer, prev, kAXUIElementDestroyedNotification as CFString)
            }
            observedDestroyedWindow = nil
            if let next = window, let observer = axObserver {
                _ = AXObserverAddNotification(
                    observer,
                    next,
                    kAXUIElementDestroyedNotification as CFString,
                    Unmanaged.passUnretained(self).toOpaque()
                )
                observedDestroyedWindow = next
            }
        }
        targetAvailable = window != nil
        if let window { currentAXWindow = window }
    }

    func capturedTarget() -> SafariWindowTarget? {
        guard targetAvailable, let window = currentAXWindow, let pid = safariPID else { return nil }
        let target = SafariWindowTarget(window: window, pid: pid, processEpoch: processEpoch)
        return isLive(target) ? target : nil
    }

    func isDefinitelyClosed(_ target: SafariWindowTarget) -> Bool {
        guard target.processEpoch == processEpoch, target.pid == safariPID else { return true }
        return AXIsProcessTrusted() && Self.isDestroyedWindow(target.window)
    }

    private static func isDestroyedWindow(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    private func isLive(_ target: SafariWindowTarget) -> Bool {
        guard AXIsProcessTrusted(), target.processEpoch == processEpoch, target.pid == safariPID,
              let running = NSRunningApplication(processIdentifier: target.pid),
              running.bundleIdentifier == Self.safariBundleID, running.launchDate == safariLaunchDate,
              let app = safariAXApp, let windows = Self.readWindows(app), windows.contains(target.window) else { return false }
        var owner: pid_t = 0
        return AXUIElementGetPid(target.window, &owner) == .success && owner == target.pid
            && Self.isStandardValidWindow(target.window)
    }

    /// Explicit user interaction only. AXRaise raises this exact window without
    /// activating Safari or cycling applications, so the composer keeps its focus.
    @discardableResult
    func raiseTrackedWindowForUserInteraction() -> Bool {
        if frontmostApp == .safariPi,
           let current = currentAXWindow,
           current == lastRaisedWindow,
           Date().timeIntervalSince(lastRaisedAt) < 2.0 {
            return true
        }
        guard isSafariRunning, AXIsProcessTrusted() else { return false }
        // A click on the displayed companion belongs to its existing binding.
        // Only a first, as-yet-unbound interaction may acquire Safari's focus;
        // an unreadable/closed established target never falls through to B.
        if currentAXWindow == nil && !isLockedToCurrentWindow {
            syncRunningSafariAndAttach(allowFollow: true)
        }
        let target = capturedTarget()
        let raised = SafariWindowInteraction.raise(target, hasPermission: { AXIsProcessTrusted() },
            windows: { [weak self] in
                guard let self, let target, self.isLive(target) else { return [] }
                return [target]
            }, isValid: { [weak self] in self?.isLive($0) == true },
            prepare: { [weak self] target in
                guard let self, self.isLive(target), let app = NSRunningApplication(processIdentifier: target.pid),
                      app.bundleIdentifier == Self.safariBundleID else { return false }
                guard !app.isHidden || app.unhide() else { return false }
                guard let minimized = Self.readBoolAttribute(target.window, kAXMinimizedAttribute as CFString) else { return false }
                return !minimized || AXUIElementSetAttributeValue(target.window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
            }, perform: { AXUIElementPerformAction($0.window, kAXRaiseAction as CFString) == .success })
        if raised {
            lastRaisedWindow = target?.window
            lastRaisedAt = Date()
            if trackedWindow == nil {
                Task { @MainActor [weak self] in
                    self?.refreshTrackedWindow(notify: true)
                }
            }
        }
        return raised
    }

    /// Reads current display geometries in AppKit coordinates and primary screen height for AX conversion.
    static func currentDisplays() -> (displays: [DisplayGeometry], primaryHeight: CGFloat) {
        let screens = NSScreen.screens
        let primaryScreen = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first
        let primaryHeight = primaryScreen?.frame.height ?? 900
        let displays = screens.map { DisplayGeometry(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        return (displays, primaryHeight)
    }

    /// Programmatically moves/resizes the currently tracked Safari window (AppKit coords).
    /// Verifies read-back geometry so callers know honestly whether Safari accepted the resize.
    @discardableResult
    func setTrackedSafariFrame(_ appKitFrame: CGRect) -> Bool {
        guard let target = capturedTarget() else { return false }
        return setSafariFrame(appKitFrame, for: target)
    }

    @discardableResult
    func setSafariFrame(_ appKitFrame: CGRect, for target: SafariWindowTarget) -> Bool {
        guard isLive(target) else { return false }
        let axWin = target.window
        let (_, primaryHeight) = Self.currentDisplays()
        let axRect = DockingGeometry.appKitToAX(appKitFrame, primaryScreenHeight: primaryHeight)

        suppressUntil = Date().addingTimeInterval(0.30)
        suppressedAXWindow = axWin

        let previousRect = Self.readAXFrame(of: axWin)
        var origin = axRect.origin
        var size = axRect.size
        guard let posVal = AXValueCreate(.cgPoint, &origin),
              let sizeVal = AXValueCreate(.cgSize, &size) else {
            return false
        }

        let isShrinking = previousRect.map {
            axRect.width < $0.width - 2 || axRect.height < $0.height - 2
        } ?? false

        if isShrinking {
            // Shrink size first so macOS doesn't clamp position before space opens up, then re-apply size.
            _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
            _ = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
            _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
        } else {
            // Expand/maximize: move origin first so window isn't pinned against screen right edge during grow.
            _ = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
            _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
            _ = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
        }

        refreshTrackedWindow(notify: false)
        guard let verifiedAX = Self.readAXFrame(of: axWin) else {
            return false
        }
        return !DockingGeometry.shouldApplyFrame(current: verifiedAX, target: axRect, tolerance: 14)
    }

    /// Lightweight one-way AX update during interactive drag-resize to avoid AX readback and CGWindowList stalls.
    func setSafariFrameLive(_ appKitFrame: CGRect, for target: SafariWindowTarget) {
        guard isLive(target) else { return }
        let axWin = target.window
        let (_, primaryHeight) = Self.currentDisplays()
        let axRect = DockingGeometry.appKitToAX(appKitFrame, primaryScreenHeight: primaryHeight)

        suppressUntil = Date().addingTimeInterval(0.30)
        suppressedAXWindow = axWin

        let previousFrame = trackedWindow?.appKitFrame
        let previousAX = previousFrame.map { DockingGeometry.appKitToAX($0, primaryScreenHeight: primaryHeight) }
        let originChanged = previousAX.map {
            abs($0.origin.x - axRect.origin.x) > 1 || abs($0.origin.y - axRect.origin.y) > 1
        } ?? true
        let isGrowingWidth = previousAX.map { axRect.width > $0.width + 1 } ?? false

        var origin = axRect.origin
        var size = axRect.size
        guard let sizeVal = AXValueCreate(.cgSize, &size) else { return }

        if originChanged, let posVal = AXValueCreate(.cgPoint, &origin) {
            if isGrowingWidth {
                _ = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
                _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
            } else {
                _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
                _ = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
            }
        } else {
            _ = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
        }

        if let current = trackedWindow {
            trackedWindow = TrackedSafariWindow(
                cgWindowNumber: current.cgWindowNumber,
                title: current.title,
                appKitFrame: appKitFrame,
                isMinimized: current.isMinimized,
                isFullScreen: current.isFullScreen
            )
        }
    }

    /// Attempts to exit macOS native full-screen on the tracked Safari window so side-by-side split can apply.
    @discardableResult
    func exitFullScreenIfNeeded() -> Bool {
        guard let axWin = capturedTarget()?.window,
              Date().timeIntervalSince(lastFullScreenExitAttempt) > 2.5,
              Self.readBoolAttribute(axWin, "AXFullScreen" as CFString) == true else {
            return false
        }
        lastFullScreenExitAttempt = Date()
        let err = AXUIElementSetAttributeValue(axWin, "AXFullScreen" as CFString, kCFBooleanFalse)
        return err == .success
    }

    /// Briefly brings Safari to the front (optional helper when user clicks "切回 Safari").
    func activateSafari() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.safariBundleID).first else {
            return
        }
        app.activate(options: [])
    }

    func refreshTrackedWindow(
        notify: Bool = true,
        allowFollow: Bool = false,
        excluding: AXUIElement? = nil,
        forceTabGroupRefresh: Bool = false,
        notifyOnlyOnLayoutChange: Bool = false
    ) {
        guard isSafariRunning else {
            updateCurrentWindow(nil)
            currentAXWindow = nil
            lockedAXWindow = nil
            if trackedWindow != nil { trackedWindow = nil }
            if activeTabGroupName != nil { activeTabGroupName = nil }
            cachedTabGroupWindow = nil; cachedTabGroupCheckedAt = .distantPast; cachedTabGroupName = nil
            cachedWindowNumberFrame = nil; cachedWindowNumberPID = nil; cachedWindowNumber = nil
            if notify { onStateChanged?() }
            return
        }

        guard AXIsProcessTrusted() else {
            updateCurrentWindow(nil)
            if trackedWindow != nil { trackedWindow = nil }
            if activeTabGroupName != nil { activeTabGroupName = nil }
            if notify { onStateChanged?() }
            return
        }

        if safariAXApp == nil, let pid = safariPID {
            attachAXObserver(for: pid)
        }

        guard let axWin = resolveTargetAXWindow(allowFollow: allowFollow, excluding: excluding) else {
            updateCurrentWindow(nil)
            if trackedWindow != nil { trackedWindow = nil }
            if activeTabGroupName != nil { activeTabGroupName = nil }
            if notify { onStateChanged?() }
            return
        }

        updateCurrentWindow(axWin)
        observeTabSelection(in: axWin)
        let now = Date()
        let detectedTabGroup: String?
        if !forceTabGroupRefresh && cachedTabGroupWindow == axWin && now.timeIntervalSince(cachedTabGroupCheckedAt) < 1.5 {
            detectedTabGroup = cachedTabGroupName
        } else {
            let freshlyRead = Self.readActiveTabGroupName(in: axWin)
            cachedTabGroupWindow = axWin
            cachedTabGroupCheckedAt = now
            cachedTabGroupName = freshlyRead
            detectedTabGroup = freshlyRead
        }
        let tabGroupChanged = updateActiveTabGroupName(detectedTabGroup)
        if isLockedToCurrentWindow && lockedAXWindow == nil {
            lockedAXWindow = axWin
        }

        guard let axRect = Self.readAXFrame(of: axWin) else {
            if trackedWindow != nil { trackedWindow = nil }
            if notify { onStateChanged?() }
            return
        }

        let (_, primaryHeight) = Self.currentDisplays()
        let appKitFrame = DockingGeometry.axToAppKit(axRect, primaryScreenHeight: primaryHeight)
        let title = Self.readStringAttribute(axWin, kAXTitleAttribute as CFString) ?? "Safari"
        let isMinimized = Self.readBoolAttribute(axWin, kAXMinimizedAttribute as CFString) ?? false
        let isFullScreen = Self.readBoolAttribute(axWin, "AXFullScreen" as CFString) ?? false
        let windowNumber: Int?
        if let pid = safariPID,
           cachedWindowNumberPID == pid,
           cachedWindowNumberFrame == axRect,
           let cachedWindowNumber {
            windowNumber = cachedWindowNumber
        } else {
            let resolvedNum = safariPID.flatMap { Self.matchCGWindowNumber(pid: $0, axFrame: axRect) }
            cachedWindowNumberPID = safariPID
            cachedWindowNumberFrame = axRect
            cachedWindowNumber = resolvedNum
            windowNumber = resolvedNum
        }

        let next = TrackedSafariWindow(
            cgWindowNumber: windowNumber,
            title: title,
            appKitFrame: appKitFrame,
            isMinimized: isMinimized,
            isFullScreen: isFullScreen
        )

        let layoutChanged = trackedWindow?.cgWindowNumber != next.cgWindowNumber
            || trackedWindow?.appKitFrame != next.appKitFrame
            || trackedWindow?.isMinimized != next.isMinimized
            || trackedWindow?.isFullScreen != next.isFullScreen
        if next != trackedWindow {
            trackedWindow = next
        }
        if notify && (!notifyOnlyOnLayoutChange || layoutChanged) {
            onStateChanged?()
        }
        if tabGroupChanged && notify {
            onSafariTabHintChanged?()
        }
    }

    /// Reads Safari's active native Tab Group name strictly from the window's AXToolbar chrome.
    /// Never descends into webpage AXWebArea or reads page content.
    private static func readActiveTabGroupName(in window: AXUIElement) -> String? {
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var index = 0
        while index < queue.count && index < 80 {
            let (node, depth) = queue[index]; index += 1
            let role = readStringAttribute(node, kAXRoleAttribute as CFString) ?? ""
            if role == "AXWebArea" || role == kAXMenuRole || role == kAXMenuBarRole || role == kAXScrollAreaRole { continue }
            if depth > 0 {
                for attr in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
                    if let text = readStringAttribute(node, attr as CFString),
                       let group = SafariTabGroupParser.parsePickerDescription(text) {
                        return group
                    }
                }
            }
            guard depth < 4, queue.count < 80 else { continue }
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &value) == .success,
               let children = value as? [AXUIElement] {
                let filtered = depth == 0 ? children.filter {
                    let r = readStringAttribute($0, kAXRoleAttribute as CFString) ?? ""
                    return r == kAXToolbarRole || r == kAXGroupRole || r == kAXSplitGroupRole
                } : children
                queue.append(contentsOf: filtered.prefix(80 - queue.count).map { ($0, depth + 1) })
            }
        }
        return nil
    }

    // MARK: - Private

    private func installWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter

        let handleAppEvent: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncRunningSafariAndAttach()
            }
        }

        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: handleAppEvent))
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: handleAppEvent))
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: handleAppEvent))
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main, using: handleAppEvent))
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main, using: handleAppEvent))
        workspaceObservers.append(nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: handleAppEvent))

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshTrackedWindow()
            }
        }
    }

    private func syncRunningSafariAndAttach(allowFollow: Bool = false, forceTabGroupRefresh: Bool = false) {
        let safariApp = NSRunningApplication.runningApplications(withBundleIdentifier: Self.safariBundleID).first
        let front = NSWorkspace.shared.frontmostApplication
        let ownBundleID = Bundle.main.bundleIdentifier

        if front?.bundleIdentifier == Self.safariBundleID {
            let becameSafari = (frontmostApp != .safari)
            if frontmostApp != .safari { frontmostApp = .safari }
            lastRaisedAt = .distantPast
            if becameSafari {
                onSafariTabHintChanged?()
            }
        } else if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            || (ownBundleID != nil && front?.bundleIdentifier == ownBundleID) {
            if frontmostApp != .safariPi { frontmostApp = .safariPi }
        } else {
            if frontmostApp != .other { frontmostApp = .other }
            lastRaisedAt = .distantPast
        }

        if let safariApp {
            if !isSafariRunning { isSafariRunning = true }
            if isSafariHidden != safariApp.isHidden { isSafariHidden = safariApp.isHidden }
            let pid = safariApp.processIdentifier
            if pid != safariPID || safariApp.launchDate != safariLaunchDate {
                processEpoch = UUID(); contextGeneration = UUID()
                currentAXWindow = nil; lockedAXWindow = nil; targetAvailable = false
                safariLaunchDate = safariApp.launchDate
                detachAXObserver()
            }
            if pid != safariPID || axObserver == nil {
                safariPID = pid
                if AXIsProcessTrusted() {
                    attachAXObserver(for: pid)
                }
            }
        } else {
            isSafariRunning = false
            isSafariHidden = false
            if safariPID != nil { processEpoch = UUID(); contextGeneration = UUID() }
            safariPID = nil; safariLaunchDate = nil; targetAvailable = false
            detachAXObserver()
            currentAXWindow = nil
            lockedAXWindow = nil
            trackedWindow = nil
        }

        refreshTrackedWindow(allowFollow: allowFollow, forceTabGroupRefresh: forceTabGroupRefresh)
    }

    private func attachAXObserver(for pid: pid_t) {
        detachAXObserver()
        guard AXIsProcessTrusted() else { return }

        let appElement = AXUIElementCreateApplication(pid)
        safariAXApp = appElement

        var observer: AXObserver?
        let callback: AXObserverCallback = { observer, element, notification, refcon in
            guard let refcon else { return }
            let tracker = Unmanaged<SafariWindowTracker>.fromOpaque(refcon).takeUnretainedValue()
            let notifName = notification as String
            Task { @MainActor in
                guard tracker.axObserver == observer else { return }
                tracker.handleAXNotification(notifName, source: element)
            }
        }

        let err = AXObserverCreate(pid, callback, &observer)
        guard err == .success, let observer else {
            return
        }

        self.axObserver = observer
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [String] = [
            kAXFocusedWindowChangedNotification,
            kAXMainWindowChangedNotification,
            kAXTitleChangedNotification,
            kAXSelectedChildrenChangedNotification,
            kAXWindowCreatedNotification,
            kAXWindowMovedNotification,
            kAXWindowResizedNotification,
            kAXWindowMiniaturizedNotification,
            kAXWindowDeminiaturizedNotification,
            kAXUIElementDestroyedNotification
        ]

        for name in notifications {
            AXObserverAddNotification(observer, appElement, name as CFString, refcon)
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private func detachAXObserver() {
        selectionTargets.removeAll(); selectionWindow = nil; selectionCheckedAt = .distantPast
        if let prev = observedDestroyedWindow, let observer = axObserver {
            _ = AXObserverRemoveNotification(observer, prev, kAXUIElementDestroyedNotification as CFString)
        }
        observedDestroyedWindow = nil
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            axObserver = nil
        }
        safariAXApp = nil
    }

    /// Observe the tab strip itself where Safari supports the notification. Never descend into
    /// AXWebArea or read page text, selection, viewport or scroll position.
    private func observeTabSelection(in window: AXUIElement) {
        guard let observer = axObserver else { return }
        guard selectionWindow != window || Date().timeIntervalSince(selectionCheckedAt) >= 10 else { return }
        for target in selectionTargets {
            AXObserverRemoveNotification(observer, target, kAXSelectedChildrenChangedNotification as CFString)
        }
        selectionTargets = []; selectionWindow = window; selectionCheckedAt = Date()
        let context = Unmanaged.passUnretained(self).toOpaque()
        var queue: [(AXUIElement, Int)] = [(window, 0)], index = 0
        while index < queue.count && index < 64 {
            let (node, depth) = queue[index]; index += 1
            let role = Self.readStringAttribute(node, kAXRoleAttribute as CFString) ?? ""
            if role == "AXWebArea" || role == kAXMenuRole || role == kAXMenuBarRole { continue }
            if role == kAXTabGroupRole || node == window {
                if AXObserverAddNotification(observer, node, kAXSelectedChildrenChangedNotification as CFString, context) == .success { selectionTargets.append(node) }
            }
            guard depth < 6, queue.count < 64 else { continue }
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &value) == .success,
               let children = value as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(64 - queue.count).map { ($0, depth + 1) })
            }
        }
    }

    func noteReadContextNotification(_ name: String) {
        // Read-generation invalidation is independent of the manually locked target.
        if name == kAXFocusedWindowChangedNotification || name == kAXMainWindowChangedNotification
            || name == kAXSelectedChildrenChangedNotification {
            contextGeneration = UUID()
        }
    }

    @discardableResult
    func updateActiveTabGroupName(_ name: String?) -> Bool {
        guard name != activeTabGroupName else { return false }
        activeTabGroupName = name
        contextGeneration = UUID()
        return true
    }

    private func handleAXNotification(_ name: String, source: AXUIElement) {
        noteReadContextNotification(name)
        if (name == kAXWindowResizedNotification || name == kAXWindowMovedNotification),
           source == suppressedAXWindow, Date() < suppressUntil {
            return
        }
        var destroyedWindow: AXUIElement?
        if name == kAXUIElementDestroyedNotification {
            let matchesCurrent = source == currentAXWindow || source == observedDestroyedWindow || (currentAXWindow.map(Self.isDestroyedWindow) ?? false)
            if matchesCurrent {
                destroyedWindow = currentAXWindow ?? source
                updateCurrentWindow(nil)
                currentAXWindow = nil
                if source == lockedAXWindow || (lockedAXWindow.map(Self.isDestroyedWindow) ?? false) {
                    lockedAXWindow = nil
                    updatingLock = true; isLockedToCurrentWindow = false; updatingLock = false
                }
            }
        }
        let needsTabGroupRefresh = name == kAXSelectedChildrenChangedNotification
            || name == kAXFocusedWindowChangedNotification
            || name == kAXMainWindowChangedNotification
            || name == kAXWindowCreatedNotification
        let isTabOnlyNotification = name == kAXTitleChangedNotification
            || name == kAXSelectedChildrenChangedNotification
        refreshTrackedWindow(
            notify: true,
            allowFollow: false,
            excluding: destroyedWindow,
            forceTabGroupRefresh: needsTabGroupRefresh,
            notifyOnlyOnLayoutChange: isTabOnlyNotification
        )

        if name == kAXWindowResizedNotification, source == currentAXWindow,
           targetAvailable, let frame = trackedWindow?.appKitFrame {
            onUserResizedSafari?(frame)
        }

        if name == kAXTitleChangedNotification
            || name == kAXSelectedChildrenChangedNotification
            || name == kAXFocusedWindowChangedNotification
            || name == kAXMainWindowChangedNotification
            || name == kAXWindowCreatedNotification
            || name == kAXUIElementDestroyedNotification {
            onSafariTabHintChanged?()
        }
    }

    private func resolveTargetAXWindow(allowFollow: Bool, excluding: AXUIElement? = nil) -> AXUIElement? {
        guard let appElement = safariAXApp, var windows = Self.readWindows(appElement) else { return nil }
        if let excluding { windows.removeAll { $0 == excluding } }
        if isLockedToCurrentWindow, let locked = lockedAXWindow, !windows.contains(locked) {
            // A temporarily incomplete AXWindows list is not destruction proof.
            guard Self.isDestroyedWindow(locked) else { return nil }
            lockedAXWindow = nil; contextGeneration = UUID()
            updatingLock = true; isLockedToCurrentWindow = false; updatingLock = false
        }
        let mayFollow = frontmostApp == .safari || allowFollow
        return SafariWindowInteraction.select(
            locked: isLockedToCurrentWindow ? lockedAXWindow : nil,
            focused: mayFollow ? Self.readElementAttribute(appElement, kAXFocusedWindowAttribute as CFString) : nil,
            main: mayFollow ? Self.readElementAttribute(appElement, kAXMainWindowAttribute as CFString) : nil,
            previous: currentAXWindow,
            windows: windows,
            isValid: Self.isStandardValidWindow,
            isMinimized: { Self.readBoolAttribute($0, kAXMinimizedAttribute as CFString) != false }
        )
    }

    private static func readWindows(_ appElement: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows
    }

    private static func isStandardValidWindow(_ element: AXUIElement) -> Bool {
        guard readStringAttribute(element, kAXRoleAttribute as CFString) == kAXWindowRole,
              readStringAttribute(element, kAXSubroleAttribute as CFString) == kAXStandardWindowSubrole,
              let frame = readAXFrame(of: element), frame.width >= 200, frame.height >= 160 else { return false }
        return true
    }

    private static func readAXFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else {
            return nil
        }

        return CGRect(origin: point, size: size)
    }

    private static func readElementAttribute(_ element: AXUIElement, _ attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private static func readStringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private static func readBoolAttribute(_ element: AXUIElement, _ attribute: CFString) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        if let num = value as? NSNumber {
            return num.boolValue
        }
        return nil
    }

    /// Finds matching CGWindowID for accurate same-layer Z-order placement relative to Safari.
    private static func matchCGWindowNumber(pid: pid_t, axFrame: CGRect) -> Int? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var bestWindowID: Int?
        var bestScore = CGFloat.greatestFiniteMagnitude

        for entry in list {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  let windowID = entry[kCGWindowNumber as String] as? Int else {
                continue
            }

            let score = abs(bounds.origin.x - axFrame.origin.x)
                + abs(bounds.origin.y - axFrame.origin.y)
                + abs(bounds.width - axFrame.width)
                + abs(bounds.height - axFrame.height)

            if score < bestScore && score < 24 {
                bestScore = score
                bestWindowID = windowID
            }
        }

        return bestWindowID
    }
}
