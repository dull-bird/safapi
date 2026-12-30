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

    @Test func smartContinuationInheritsDerivedAndSameTabLinksWithoutWorkspaceAndSplitsCleanly() throws {
        let suite = "SafaPiTests.Continuity." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-cont-" + UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        let prefs = CompanionPreferences(defaults: defaults)
        let archive = ConversationArchive(root: root.appendingPathComponent("conversations"))
        let monitor = SafariTabMonitor(
            bridge: AppleEventsSafariBridge(),
            tracker: SafariWindowTracker(),
            preferences: prefs,
            conversations: archive
        )

        // 1) Active page with a real user conversation (no workspace folder bound).
        let tabA = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Attention Paper", url: "https://arxiv.org/abs/2501.04210", isActive: true)
        let unrelatedTab = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "Bilibili", url: "https://www.bilibili.com/video/BV1abc", isActive: false)
        monitor.applyFixtureSnapshot(SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Attention Paper", tabs: [tabA, unrelatedTab])]
        ))
        let scopeA = monitor.workspace.scopeID
        var chatA = PiChatTranscript()
        chatA.appendLocalUserMessage(displayText: "解释论文核心公式")
        try archive.save(chatA, key: scopeA, ephemeral: false, context: monitor.workspace.contextHint(for: scopeA, registry: monitor.registry))

        // 2) User clicks a button/link on Tab A -> opens adjacent Tab B (GitHub repo).
        let tabAInactive = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: tabA.title, url: tabA.url, isActive: false)
        let tabB = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "Reference Repo", url: "https://github.com/org/repo", isActive: true)
        let shiftedUnrelated = SafariTabMetadata(id: "1:3", windowId: 1, tabIndex: 3, title: unrelatedTab.title, url: unrelatedTab.url, isActive: false)
        monitor.applyFixtureSnapshot(SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Reference Repo", tabs: [tabAInactive, tabB, shiftedUnrelated])]
        ), inheritContext: true)
        #expect(monitor.workspace.scopeID == scopeA)
        #expect(monitor.workspace.autoContinuation?.kind == .derivedNewTab)
        #expect(monitor.workspace.isAutoContinuedOnCurrentTab(url: tabB.url))

        // 3) User clicks a link inside Tab B (same-tab navigation to docs) -> still continues scopeA!
        let tabBNext = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "Repo Docs", url: "https://github.com/org/repo/blob/main/README.md", isActive: true)
        monitor.applyFixtureSnapshot(SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Repo Docs", tabs: [tabAInactive, tabBNext, shiftedUnrelated])]
        ), inheritContext: true)
        #expect(monitor.workspace.scopeID == scopeA)
        #expect(monitor.workspace.autoContinuation?.kind == .sameTabNavigation)

        // 4) Switching to pre-existing unrelated Bilibili tab switches context cleanly!
        let tabBInactive = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: tabBNext.title, url: tabBNext.url, isActive: false)
        let unrelatedActive = SafariTabMetadata(id: "1:3", windowId: 1, tabIndex: 3, title: unrelatedTab.title, url: unrelatedTab.url, isActive: true)
        monitor.applyFixtureSnapshot(SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Bilibili", tabs: [tabAInactive, tabBInactive, unrelatedActive])]
        ), inheritContext: true)
        #expect(monitor.workspace.scopeID != scopeA)

        // 5) Returning to Tab B and clicking "Split New" creates an isolated new conversation without harming Tab A.
        monitor.applyFixtureSnapshot(SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Repo Docs", tabs: [tabAInactive, tabBNext, shiftedUnrelated])]
        ), inheritContext: true)
        #expect(monitor.workspace.scopeID == scopeA)
        monitor.workspace.splitCurrentTabIntoNewConversation(registry: monitor.registry)
        #expect(monitor.workspace.scopeID != scopeA)
        #expect(monitor.workspace.autoContinuation == nil)

        // Tab A still maps back to scopeA.
        let tabAAgain = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: tabA.title, url: tabA.url, isActive: true)
        monitor.applyFixtureSnapshot(SafariWorkspaceSnapshot(
            capturedAt: Date(),
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Attention Paper", tabs: [tabAAgain, tabBInactive, shiftedUnrelated])]
        ), inheritContext: true)
        #expect(monitor.workspace.scopeID == scopeA)
    }

    @Test func contextPinningBookmarksAndIncludeCurrentPageWorkEndToEnd() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-pinbm-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let archive = ConversationArchive(root: root.appendingPathComponent("conversations"))
        let ws = TopicWorkspace(archive: archive, isEphemeral: { false })

        var regA = SafariTabRegistry()
        _ = regA.updateActiveTab(SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Swift Docs", url: "https://docs.swift.org/guide", isActive: true))
        var regB = SafariTabRegistry()
        _ = regB.updateActiveTab(SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "GitHub Repo", url: "https://github.com/apple/swift", isActive: true))

        ws.update(regA)
        let scopeA = ws.scopeID
        var tA = PiChatTranscript()
        tA.appendLocalUserMessage(displayText: "解释 Sendable 隔离规则")
        try archive.save(tA, key: scopeA, ephemeral: false, context: ws.contextHint(for: scopeA, registry: regA))

        // Bookmark persists across archive reloads and appears in bookmarked section.
        #expect(archive.toggleBookmark(scopeA, ephemeral: false) == true)
        let reloaded = ConversationArchive(root: root.appendingPathComponent("conversations"))
        #expect(reloaded.isBookmarked(scopeA, ephemeral: false))
        let strip = reloaded.stripConversations(ephemeral: false)
        #expect(strip.bookmarked.map(\.id) == [scopeA])
        #expect(strip.recent.isEmpty)

        // Pinning keeps scopeA locked across tab switches without entering historical isolation.
        ws.toggleContextPin(registry: regA)
        #expect(ws.isContextPinned)
        ws.update(regB)
        #expect(ws.scopeID == scopeA)
        #expect(!ws.isViewingHistoricalOverride)
        // Pinned context preserves original site metadata in archive.
        #expect(ws.contextHint(for: scopeA, registry: regB) == nil)

        // Unpinning resumes automatic tab switching.
        ws.toggleContextPin(registry: regB)
        #expect(!ws.isContextPinned)
        #expect(ws.scopeID != scopeA)

        // Selecting bookmark switches sidebar gently (historical override), then "Include Page" merges tab B cleanly.
        ws.selectHistoricalConversation(scopeA, registry: regB)
        #expect(ws.scopeID == scopeA && ws.isViewingHistoricalOverride)
        ws.attachCurrentTabToDisplayedConversation(registry: regB)
        #expect(ws.scopeID == scopeA && !ws.isViewingHistoricalOverride)
        ws.update(regB)
        #expect(ws.scopeID == scopeA && !ws.isViewingHistoricalOverride)

        // Deleting a bookmarked conversation removes it from bookmarks too.
        try archive.deleteConversation(key: scopeA, ephemeral: false)
        #expect(!archive.isBookmarked(scopeA, ephemeral: false))
    }
}
