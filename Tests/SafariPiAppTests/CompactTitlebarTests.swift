import AppKit
import SafariPiCore
import SwiftUI
import Testing
@testable import SafariPiApp

@MainActor struct CompactTitlebarTests {
    @Test func nativeButtonsAndAccessoriesShareOneRowAtAllSupportedWidths() {
        _ = NSApplication.shared
        for width in [360, 420, 820] {
            let window = CompanionPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: 500), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let ui = CompanionPresentation()
            CompactTitlebar.install(on: window, identity: CompactTitlebarIdentity(status: "窄屏浮层", color: .orange), actions: CompactTitlebarActions(presentation: ui, snap: {}, newConversation: {}, tabs: Text("Fixture tabs"), settings: Text("Fixture settings")))
            let report = titlebarGeometry(window)
            #expect(report.passed, "Native titlebar geometry: \(report)")
            #expect(window.standardWindowButton(.closeButton)?.isEnabled == true)
            #expect(window.titlebarAccessoryViewControllers.map(\.layoutAttribute) == [.left, .right])
            #expect(window.titlebarAccessoryViewControllers.allSatisfy { $0.view.mouseDownCanMoveWindow })
            window.close()
        }
    }
    @Test func bodyAndTitlebarShareStagingWithoutDuplicatesOrSilentLoss() {
        let ui = CompanionPresentation()
        let a = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "A", url: "https://example.com/a", isActive: true)
        let b = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "B", url: "https://example.com/b", isActive: false)
        ui.stage(.tabMetadata(a)); ui.stage(.tabMetadata(a))
        #expect(ui.stagedAttachments.count == 1)
        ui.stage(.workspaceTabs([a])); ui.stage(.workspaceTabs([b]))
        #expect(ui.stagedAttachments.count == 2)
        ui.showsTabs = true; ui.showsTabs = false
        #expect(ui.stagedAttachments.count == 2)
    }
    @Test func escapeDismissesTitlebarPopoverWithoutClosingPanelWhileCloseButtonStillCloses() {
        _ = NSApplication.shared
        final class CloseSpy: NSObject, NSWindowDelegate {
            var shouldCloseCalls = 0
            func windowShouldClose(_ sender: NSWindow) -> Bool { shouldCloseCalls += 1; return false }
        }
        let window = CompanionPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let spy = CloseSpy()
        window.delegate = spy
        let ui = CompanionPresentation()
        window.onCancelOperation = {
            let hadPopover = ui.showsTabs || ui.showsSettings
            ui.closePopovers()
            return hadPopover
        }
        ui.showsSettings = true
        window.cancelOperation(nil)
        #expect(!ui.showsSettings && !ui.showsTabs && spy.shouldCloseCalls == 0)
        window.cancelOperation(nil)
        #expect(spy.shouldCloseCalls == 0)
        window.performClose(nil)
        #expect(spy.shouldCloseCalls == 1)
        window.close()
    }
    @Test func panelOnlyRequestsBrowserRaiseForItsOwnMouseDownNotMotionOrKeying() throws {
        _ = NSApplication.shared
        let panel = CompanionPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        var requests = 0
        panel.onUserMouseDown = { requests += 1 }
        for type: NSEvent.EventType in [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 30, y: 30),
                modifierFlags: [], timestamp: 1, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0))
            panel.sendEvent(event)
        }
        #expect(requests == 2)
    }

    @Test func panelInitPreservesAutomaticPanelWidthPreference() {
        _ = NSApplication.shared
        let suite = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-autowidth-" + UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let preferences = CompanionPreferences(defaults: defaults)
        preferences.automaticPanelWidth = true
        preferences.preferredPanelWidth = 480
        let tracker = SafariWindowTracker()
        let bridge = AppleEventsSafariBridge()
        let companion = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("p.json"), memoryFile: root.appendingPathComponent("m.json"))
        let tabs = SafariTabMonitor(bridge: bridge, tracker: tracker, preferences: preferences, companion: companion)
        let backend = PiRpcClient(preferences: preferences, conversations: ConversationArchive(root: root.appendingPathComponent("c")))
        backend.disableChildLaunch = true
        var raiseRequests = 0
        let controller = CompanionPanelController(
            tracker: tracker,
            permissions: PermissionsManager(checkTrust: { true }, prompt: {}, openSettings: {}),
            safariBridge: bridge,
            tabMonitor: tabs,
            piBackend: backend,
            performance: PerformanceMonitor(defaults: defaults, logFile: root.appendingPathComponent("perf.jsonl")),
            preferences: preferences,
            defaults: defaults,
            bringSafariForward: { raiseRequests += 1; return false }
        )
        let originalPanel = ObjectIdentifier(controller.fixturePanel)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        controller.fixturePanel.contentView?.addSubview(textView)
        controller.fixturePanel.makeFirstResponder(textView)
        let responder = controller.fixturePanel.firstResponder
        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: controller.fixturePanel))
        controller.syncLayoutAndPresentation(forceActivateIfNoSafari: false)
        #expect(raiseRequests == 0)
        controller.fixturePanel.onUserMouseDown?()
        #expect(raiseRequests == 1)
        controller.bringSafariForwardForUserInteraction()
        #expect(raiseRequests == 2 && ObjectIdentifier(controller.fixturePanel) == originalPanel)
        #expect(controller.fixturePanel.firstResponder === responder)
        #expect(controller.automaticPanelWidth == true)
        #expect(preferences.automaticPanelWidth == true)
        #expect(abs(controller.fixturePanel.frame.width - controller.dockingConfig.preferredPanelWidth) <= 1)

        controller.isPinnedOnTop = true
        #expect(controller.fixturePanel.level == .floating)
        #expect(controller.fixturePanel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(!controller.fixturePanel.collectionBehavior.contains(.moveToActiveSpace))

        controller.isPinnedOnTop = false
        #expect(controller.fixturePanel.level == .normal)
        #expect(controller.fixturePanel.collectionBehavior.contains(.moveToActiveSpace))
        #expect(!controller.fixturePanel.collectionBehavior.contains(.canJoinAllSpaces))

        controller.fixturePanel.close()
    }

    @Test func persistentUserHideSurvivesAppSwitchUntilExplicitReopen() {
        _ = NSApplication.shared
        let suite = "SafaPiPersistentHide." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-hide-" + UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let preferences = CompanionPreferences(defaults: defaults)
        let tracker = SafariWindowTracker()
        let bridge = AppleEventsSafariBridge()
        let companion = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("p.json"), memoryFile: root.appendingPathComponent("m.json"))
        let tabs = SafariTabMonitor(bridge: bridge, tracker: tracker, preferences: preferences, companion: companion)
        let backend = PiRpcClient(preferences: preferences, conversations: ConversationArchive(root: root.appendingPathComponent("c")))
        backend.disableChildLaunch = true
        let controller = CompanionPanelController(
            tracker: tracker,
            permissions: PermissionsManager(checkTrust: { true }, prompt: {}, openSettings: {}),
            safariBridge: bridge,
            tabMonitor: tabs,
            piBackend: backend,
            performance: PerformanceMonitor(defaults: defaults, logFile: root.appendingPathComponent("perf.jsonl")),
            preferences: preferences,
            defaults: defaults
        )
        defer { controller.fixturePanel.close() }

        controller.hideAndOptionallyRestore()
        #expect(controller.isUserHidden)
        #expect(preferences.isUserHidden)
        #expect(!controller.isDockedEnabled)
        #expect(!controller.isVisible)

        // Switching to another app and back to Safari must keep it hidden.
        tracker.applyFixtureFrontmostApp(.other)
        tracker.applyFixtureFrontmostApp(.safari)
        controller.showAndDock(focusPanel: false)
        #expect(controller.isUserHidden)
        #expect(!controller.isDockedEnabled)

        // Explicit reopen / toggle clears isUserHidden and enables docking again.
        controller.toggleFromUserTrigger()
        #expect(!controller.isUserHidden)
        #expect(!preferences.isUserHidden)
        #expect(controller.isDockedEnabled)

        // Relaunching with persisted isUserHidden keeps panel hidden initially.
        controller.hideAndOptionallyRestore()
        let relaunched = CompanionPanelController(
            tracker: tracker,
            permissions: PermissionsManager(checkTrust: { true }, prompt: {}, openSettings: {}),
            safariBridge: bridge,
            tabMonitor: tabs,
            piBackend: backend,
            performance: PerformanceMonitor(defaults: defaults, logFile: root.appendingPathComponent("perf2.jsonl")),
            preferences: preferences,
            defaults: defaults
        )
        defer { relaunched.fixturePanel.close() }
        #expect(relaunched.isUserHidden)
        #expect(!relaunched.isDockedEnabled)
    }

    @Test func updateToggleShortcutPersistsOnSuccessAndRejectsFailure() {
        _ = NSApplication.shared
        let suite = "SafaPiUpdateShortcut." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-hotkey-" + UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let preferences = CompanionPreferences(defaults: defaults)
        let tracker = SafariWindowTracker()
        let bridge = AppleEventsSafariBridge()
        let companion = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("p.json"), memoryFile: root.appendingPathComponent("m.json"))
        let tabs = SafariTabMonitor(bridge: bridge, tracker: tracker, preferences: preferences, companion: companion)
        let backend = PiRpcClient(preferences: preferences, conversations: ConversationArchive(root: root.appendingPathComponent("c")))
        backend.disableChildLaunch = true
        let controller = CompanionPanelController(
            tracker: tracker,
            permissions: PermissionsManager(checkTrust: { true }, prompt: {}, openSettings: {}),
            safariBridge: bridge,
            tabMonitor: tabs,
            piBackend: backend,
            performance: PerformanceMonitor(defaults: defaults, logFile: root.appendingPathComponent("perf.jsonl")),
            preferences: preferences,
            defaults: defaults
        )
        defer { controller.fixturePanel.close() }

        let custom = GlobalShortcut(
            keyCode: 40,
            carbonModifiers: GlobalShortcut.controlModifier | GlobalShortcut.cmdModifier
        )
        var shouldAccept = false
        var notifiedShortcut: GlobalShortcut?
        controller.onUpdateToggleShortcut = { _ in shouldAccept }
        controller.onToggleShortcutChanged = { notifiedShortcut = $0 }

        #expect(!controller.updateToggleShortcut(custom))
        #expect(controller.toggleShortcut == .defaultToggle)
        #expect(preferences.togglePanelShortcut == .defaultToggle)
        #expect(notifiedShortcut == nil)

        shouldAccept = true
        #expect(controller.updateToggleShortcut(custom))
        #expect(controller.toggleShortcut == custom)
        #expect(preferences.togglePanelShortcut == custom)
        #expect(notifiedShortcut == custom)

        #expect(controller.resetToggleShortcut())
        #expect(controller.toggleShortcut == .defaultToggle)
        #expect(preferences.togglePanelShortcut == .defaultToggle)
    }
}
