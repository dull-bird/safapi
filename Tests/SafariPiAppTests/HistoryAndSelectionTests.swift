import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor
struct HistoryAndSelectionTests {
    @Test func historicalOverrideBlocksProactiveIntroAndIsolatesUnrelatedPageContext() async {
        let suite = "SafaPiTests.History." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-history-test-" + UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let prefs = CompanionPreferences(defaults: defaults)
        let archive = ConversationArchive(root: root.appendingPathComponent("conversations"))
        let tracker = SafariWindowTracker()
        let bridge = AppleEventsSafariBridge()
        let companion = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )
        let monitor = SafariTabMonitor(
            bridge: bridge,
            tracker: tracker,
            preferences: prefs,
            companion: companion,
            conversations: archive
        )
        let backend = PiRpcClient(preferences: prefs, conversations: archive)
        backend.disableChildLaunch = true
        let coordinator = ProactiveLearningCoordinator(tabs: monitor, backend: backend)
        coordinator.isVisible = { true }

        // Save an older historical conversation on a completely different URL
        let oldScope = UUID().uuidString
        var oldTranscript = PiChatTranscript()
        oldTranscript.appendLocalUserMessage(displayText: "解释单向流式语音合成接口", attachments: [])
        try? archive.save(
            oldTranscript,
            key: oldScope,
            ephemeral: false,
            context: ConversationContextHint(
                title: "单向流式语音合成(HTTP) — 火山引擎",
                url: "https://www.volcengine.com/docs/6561/1598757",
                nativeTabGroup: nil
            )
        )

        // Simulate Safari currently sitting on a different webpage
        let activeTab = SafariTabMetadata(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Google Builders Hub",
            url: "https://me.developers.google.com/benefits",
            isActive: true
        )
        let snapshot = SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Google Builders Hub", tabs: [activeTab])]
        )
        monitor.applyFixtureSnapshot(snapshot)
        monitor.workspace.selectHistoricalConversation(oldScope, registry: monitor.registry)

        #expect(monitor.workspace.isViewingHistoricalOverride == true)
        #expect(monitor.workspace.scopeID == oldScope)

        coordinator.consider(settleSeconds: 0.05)
        #expect(companion.proactiveStatus == "")

        let result = await monitor.contextForPrompt(existing: [])
        #expect(result.attachments.isEmpty)
        #expect(result.awareness?.contains("避免污染历史对话上下文") == true)
    }

    @Test func recordRecentlyClosedTabsCapturesDroppedPublicTabsAndClearsWhenReopened() {
        let suite = "SafaPiTests.ClosedTabs." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-closed-test-" + UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let prefs = CompanionPreferences(defaults: defaults)
        let monitor = SafariTabMonitor(
            bridge: AppleEventsSafariBridge(),
            tracker: SafariWindowTracker(),
            preferences: prefs,
            conversations: ConversationArchive(root: root.appendingPathComponent("conversations"))
        )

        let tabA = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "arXiv", url: "https://arxiv.org/abs/2501.04210", host: "arxiv.org", isActive: true)
        let tabB = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "Swift Collections", url: "https://github.com/apple/swift-collections", host: "github.com", isActive: false)
        let privTab = TrackedTabInfo(id: "1:3", windowId: 1, tabIndex: 3, title: "Sign in", url: "https://accounts.example.com/login?token=abc", host: "accounts.example.com", isActive: false)

        monitor.recordRecentlyClosedTabs(previous: [tabA, tabB, privTab], current: [tabA])
        #expect(monitor.recentlyClosedTabs.map(\.url) == [tabB.url])

        monitor.recordRecentlyClosedTabs(previous: [tabA], current: [tabA, tabB])
        #expect(!monitor.recentlyClosedTabs.contains(where: { $0.url == tabB.url }))
    }

    @Test func bindScopeToLiveTabExitsHistoricalOverrideAndPreservesScope() {
        let suite = "SafaPiTests.Rebind." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-rebind-test-" + UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let archive = ConversationArchive(root: root.appendingPathComponent("conversations"))
        let workspace = TopicWorkspace(archive: archive)
        let oldScope = UUID().uuidString
        let liveTab = TrackedTabInfo(
            id: "1:4",
            windowId: 1,
            tabIndex: 4,
            title: "arXiv Paper",
            url: "https://arxiv.org/abs/2501.04210",
            host: "arxiv.org",
            isActive: true
        )
        var reg = SafariTabRegistry()
        let meta = liveTab.asMetadata
        _ = reg.update(from: SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "arXiv", tabs: [meta])]
        ))

        workspace.bindScopeToLiveTab(oldScope, tab: liveTab, url: liveTab.url)
        workspace.update(reg, nativeTabGroup: nil)
        #expect(workspace.isViewingHistoricalOverride == false)
        #expect(workspace.scopeID == oldScope)
    }
}
