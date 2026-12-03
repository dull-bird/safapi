import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor struct ConversationArchiveTests {
    @Test func retiringScopeNeverReceivesNewPageOrGroupMetadata() throws {
        let groups: [(String?, String?)] = [(nil, nil), ("Group A", "Group B"), ("Group A", nil)]
        for ephemeral in [false, true] {
            for (groupA, groupB) in groups {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-context-origin-" + UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root) }
                let archive = ConversationArchive(root: root)
                let workspace = TopicWorkspace(archive: archive, isEphemeral: { ephemeral })
                var a = SafariTabRegistry()
                a.updateActiveTab(SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Page A", url: "https://docs.example.org/a", isActive: true))
                var b = SafariTabRegistry()
                b.updateActiveTab(SafariTabMetadata(id: "2:1", windowId: 2, tabIndex: 1, title: "Page B", url: "https://other.example.org/b", isActive: true))
                workspace.update(a, nativeTabGroup: groupA)
                let oldScope = workspace.scopeID
                var transcript = PiChatTranscript()
                transcript.appendLocalUserMessage(displayText: "Question from A")
                try archive.save(transcript, key: oldScope, ephemeral: ephemeral, context: workspace.contextHint(for: oldScope, registry: a))
                let original = try #require(archive.record(for: oldScope, ephemeral: ephemeral))
                var calls = 0
                var retiringHint: ConversationContextHint?
                // Production requestConversation saves the retiring transcript after workspace.scopeID changes.
                workspace.onChange = { _ in
                    calls += 1
                    retiringHint = workspace.contextHint(for: oldScope, registry: b)
                }
                workspace.update(b, nativeTabGroup: groupB)
                workspace.onChange = nil
                #expect(calls == 1)
                #expect(workspace.scopeID != oldScope)
                #expect(retiringHint == nil)
                transcript.appendLocalUserMessage(displayText: "Retiring transcript still saves")
                try archive.save(transcript, key: oldScope, ephemeral: ephemeral, context: retiringHint)
                let retained = try #require(archive.record(for: oldScope, ephemeral: ephemeral))
                #expect(retained.pageURL == original.pageURL)
                #expect(retained.pageKey == original.pageKey)
                #expect(retained.siteHost == original.siteHost)
                #expect(retained.nativeTabGroup == original.nativeTabGroup)
                #expect(try archive.load(key: oldScope, ephemeral: ephemeral).transcript == transcript)
                let current = workspace.contextHint(for: workspace.scopeID, registry: b)
                #expect(current?.url == b.activeTab?.url)
                #expect(current?.nativeTabGroup == groupB)
                // Both ways of leaving unrelated History must preserve A as well.
                for leaveByReturn in [true, false] {
                    workspace.selectHistoricalConversation(oldScope, registry: b)
                    #expect(workspace.contextHint(for: oldScope, registry: b) == nil)
                    var exitCalls = 0
                    var exitHint: ConversationContextHint?
                    workspace.onChange = { _ in
                        exitCalls += 1
                        exitHint = workspace.contextHint(for: oldScope, registry: b)
                    }
                    if leaveByReturn {
                        workspace.returnToCurrentPage(registry: b)
                    } else {
                        var c = SafariTabRegistry()
                        c.updateActiveTab(SafariTabMetadata(id: "3:1", windowId: 3, tabIndex: 1, title: "Page C", url: "https://third.example.org/c", isActive: true))
                        workspace.update(c, nativeTabGroup: groupB)
                    }
                    workspace.onChange = nil
                    #expect(exitCalls == 1)
                    #expect(exitHint == nil)
                    try archive.save(transcript, key: oldScope, ephemeral: ephemeral, context: exitHint)
                    let afterExit = try #require(archive.record(for: oldScope, ephemeral: ephemeral))
                    #expect(afterExit.pageURL == original.pageURL)
                    #expect(afterExit.nativeTabGroup == original.nativeTabGroup)
                }
            }
        }
    }

    @Test func visibleHistorySwitchesImmediatelyButMissingNativeACKStillBlocksSendsAndOrigins() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let archive = ConversationArchive(root: folder), preferences = CompanionPreferences(defaults: defaults)
        preferences.piEphemeralSession = true
        var first = PiChatTranscript(); first.appendLocalUserMessage(displayText: "A visible history")
        var second = PiChatTranscript(); second.appendLocalUserMessage(displayText: "B visible history")
        let b = UUID().uuidString
        try archive.save(first, key: "standalone", ephemeral: true)
        try archive.save(second, key: b, ephemeral: true)
        let backend = PiRpcClient(preferences: preferences, conversations: archive)
        backend.disableChildLaunch = true
        defer { backend.stop() }
        backend.requestConversation(b)
        #expect(backend.displayedConversationScope == b)
        #expect(backend.displayedTranscript == second)
        #expect(backend.conversationScope == "standalone") // Real binding is never forged for UI speed.
        #expect(backend.transcript.entries.isEmpty)
        #expect(backend.isSwitchingConversation && backend.captureConversationOrigin() == nil)
        let bGeneration = backend.conversationGeneration
        backend.requestConversation("standalone")
        #expect(backend.displayedTranscript == first)
        #expect(backend.conversationGeneration != bGeneration)
        backend.requestConversation(b)
        #expect(backend.displayedTranscript == second)
        await Task.yield() // Offline startup is intentionally rejected, not silently replaced.
        #expect(backend.childPID == nil && backend.captureConversationOrigin() == nil)
        let sent = await backend.sendPrompt(userText: "Must not be sent without native ACK", attachments: [], awarenessHeader: nil)
        #expect(!sent)
        #expect(try archive.load(key: b, ephemeral: true).transcript == second)
        backend.ephemeralSession = false
        #expect(backend.displayedTranscript.entries.isEmpty)
    }

    @Test func privatePersistentAndEphemeralScopesRemainSeparate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = ConversationArchive(root: folder)
        var original = PiChatTranscript(); original.appendLocalUserMessage(displayText: "Synthetic A", attachments: [])
        let a = UUID().uuidString, b = UUID().uuidString
        try archive.save(original, key: a, ephemeral: true, sessionFile: "/must-not-be-a-transient-bookmark.jsonl")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(try archive.load(key: a, ephemeral: true).transcript == original)
        #expect(try archive.load(key: a, ephemeral: true).sessionFile == nil)
        #expect(try archive.load(key: b, ephemeral: true).transcript.entries.isEmpty)
        try archive.save(original, key: a, ephemeral: false, sessionFile: "/synthetic/sessions/a.jsonl")
        let restored = try archive.load(key: a, ephemeral: false)
        #expect(restored.transcript == original)
        #expect(restored.sessionFile == "/synthetic/sessions/a.jsonl")
        let attrs = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(a + ".json").path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(throws: (any Error).self) { try archive.load(key: "../../other", ephemeral: false) }
        archive.clearTransient()
        #expect(try archive.load(key: a, ephemeral: true).transcript.entries.isEmpty)
        #expect(try archive.load(key: a, ephemeral: false).transcript == original)
    }

    @Test func legacyArchivesWithoutMetadataAreDiscoveredIndexedAndBoundOnRestart() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-legacy-" + UUID().uuidString)
        let convRoot = base.appendingPathComponent("conversations")
        let sessRoot = base.appendingPathComponent("sessions")
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: convRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sessRoot, withIntermediateDirectories: true)

        let legacyScope = UUID().uuidString
        let emptyScope = UUID().uuidString
        let sessionFile = sessRoot.appendingPathComponent("legacy-session.jsonl")
        try Data("{\"type\":\"session\"}\n".utf8).write(to: sessionFile)

        // Write a 0.6.2-style JSON archive WITHOUT `metadata` field
        var transcript = PiChatTranscript()
        transcript.appendPreparedAssistant(
            text: "这是一篇关于分布式共识的导读。",
            model: "GPT-6.1 Terra",
            id: "prep-1",
            sourceTitle: "Raft 论文笔记",
            sourceURL: "https://raft.github.io/raft.pdf?utm_source=test"
        )
        transcript.appendLocalUserMessage(displayText: "为什么需要 Term 任期编号？")
        struct LegacyPayload: Codable {
            var transcript: PiChatTranscript
            var sessionFile: String?
        }
        let legacyData = try JSONEncoder().encode(LegacyPayload(transcript: transcript, sessionFile: sessionFile.path))
        try legacyData.write(to: convRoot.appendingPathComponent(legacyScope + ".json"))

        // Also write an empty placeholder file like 0.6.2 created on unchatted tabs
        let emptyData = try JSONEncoder().encode(LegacyPayload(transcript: PiChatTranscript(), sessionFile: nil))
        try emptyData.write(to: convRoot.appendingPathComponent(emptyScope + ".json"))

        let archive = ConversationArchive(root: convRoot, sessionsRoot: sessRoot)
        let list = archive.listConversations(ephemeral: false)
        #expect(list.count == 1)
        let rec = try #require(list.first)
        #expect(rec.id == legacyScope)
        #expect(rec.title == "为什么需要 Term 任期编号？")
        #expect(rec.siteHost == "raft.github.io")
        #expect(rec.pageKey == "https://raft.github.io/raft.pdf")
        #expect(rec.messageCount == 2)
        #expect(rec.userMessageCount == 1)

        // Active page binding should automatically point to the recovered legacy chat!
        let binding = try #require(WebConversationIdentity.bindingKey(url: "https://raft.github.io/raft.pdf", nativeTabGroup: nil))
        #expect(archive.activeScope(forBinding: binding, ephemeral: false) == legacyScope)

        // Index file must persist with 0600 permissions and reload cleanly on next launch.
        let indexPath = convRoot.appendingPathComponent("index.json").path
        let attrs = try FileManager.default.attributesOfItem(atPath: indexPath)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let restarted = ConversationArchive(root: convRoot, sessionsRoot: sessRoot)
        #expect(restarted.listConversations(ephemeral: false).map(\.id) == [legacyScope])
        #expect(restarted.activeScope(forBinding: binding, ephemeral: false) == legacyScope)
    }

    @Test func deleteConversationCleansUpOrphanSessionSafelyAndBlocksOutsidePaths() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-del-" + UUID().uuidString)
        let convRoot = base.appendingPathComponent("conversations")
        let sessRoot = base.appendingPathComponent("sessions")
        let outsideFile = base.appendingPathComponent("must-stay.jsonl")
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: sessRoot, withIntermediateDirectories: true)

        let orphanSession = sessRoot.appendingPathComponent("orphan.jsonl")
        let sharedSession = sessRoot.appendingPathComponent("shared.jsonl")
        try Data("orphan\n".utf8).write(to: orphanSession)
        try Data("shared\n".utf8).write(to: sharedSession)
        try Data("outside\n".utf8).write(to: outsideFile)

        let archive = ConversationArchive(root: convRoot, sessionsRoot: sessRoot)
        let scopeA = UUID().uuidString
        let scopeB = UUID().uuidString
        let scopeC = UUID().uuidString
        let scopeOutside = UUID().uuidString

        var t = PiChatTranscript()
        t.appendLocalUserMessage(displayText: "问题内容")

        let ctxA = ConversationContextHint(title: "页面A", url: "https://docs.example.org/a", nativeTabGroup: nil)
        let ctxB = ConversationContextHint(title: "页面B", url: "https://docs.example.org/b", nativeTabGroup: nil)
        try archive.save(t, key: scopeA, ephemeral: false, sessionFile: orphanSession.path, context: ctxA)
        try archive.save(t, key: scopeB, ephemeral: false, sessionFile: sharedSession.path, context: ctxB)
        try archive.save(t, key: scopeC, ephemeral: false, sessionFile: sharedSession.path, context: ctxB)
        try archive.save(t, key: scopeOutside, ephemeral: false, sessionFile: outsideFile.path, context: ctxA)

        let bindingA = try #require(WebConversationIdentity.bindingKey(url: "https://docs.example.org/a", nativeTabGroup: nil))
        archive.setActiveScope(scopeA, forBinding: bindingA, ephemeral: false)

        // Filter by sameSite matches all docs.example.org records
        let sameSite = archive.filteredConversations(
            ephemeral: false,
            filter: .sameSite,
            activeScopeID: scopeA,
            currentURL: "https://docs.example.org/dynamic-route-999",
            nativeTabGroup: nil,
            query: ""
        )
        #expect(sameSite.count == 4)

        // Delete scopeA -> removes archive file, clears binding, removes orphan .jsonl inside sessionsRoot
        try archive.deleteConversation(key: scopeA, ephemeral: false)
        #expect(archive.activeScope(forBinding: bindingA, ephemeral: false) == nil)
        #expect(!FileManager.default.fileExists(atPath: convRoot.appendingPathComponent(scopeA + ".json").path))
        #expect(!FileManager.default.fileExists(atPath: orphanSession.path))

        // Delete scopeB -> sharedSession must remain because scopeC still references it
        try archive.deleteConversation(key: scopeB, ephemeral: false)
        #expect(FileManager.default.fileExists(atPath: sharedSession.path))

        // Delete scopeOutside -> file outside sessionsRoot MUST NEVER be deleted!
        try archive.deleteConversation(key: scopeOutside, ephemeral: false)
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))

        // Path traversal key must throw
        #expect(throws: (any Error).self) { try archive.deleteConversation(key: "../index", ephemeral: false) }
    }

    @Test func workspacePersistsPageAndTabGroupScopesAcrossRestartsSupportsNewChatAndManualHistoryOverride() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-ws-" + UUID().uuidString)
        let convRoot = base.appendingPathComponent("conversations")
        let sessRoot = base.appendingPathComponent("sessions")
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: sessRoot, withIntermediateDirectories: true)

        let tabA = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "文档 A", url: "https://docs.example.org/a?utm_source=x", host: "docs.example.org", isActive: true)
        let tabB = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "文档 B", url: "https://docs.example.org/b", host: "docs.example.org", isActive: true)

        var regA = SafariTabRegistry()
        _ = regA.updateActiveTab(SafariTabMetadata(id: tabA.id, windowId: tabA.windowId, tabIndex: tabA.tabIndex, title: tabA.title, url: tabA.url, isActive: true))
        var regB = SafariTabRegistry()
        _ = regB.updateActiveTab(SafariTabMetadata(id: tabB.id, windowId: tabB.windowId, tabIndex: tabB.tabIndex, title: tabB.title, url: tabB.url, isActive: true))

        // 1) Page scope stays deterministic across app restarts even with tracking params
        let archive1 = ConversationArchive(root: convRoot, sessionsRoot: sessRoot)
        let ws1 = TopicWorkspace(archive: archive1, isEphemeral: { false })
        ws1.update(regA, nativeTabGroup: nil)
        let firstScope = ws1.scopeID
        #expect(UUID(uuidString: firstScope) != nil)

        var t1 = PiChatTranscript()
        t1.appendLocalUserMessage(displayText: "第一段对话问题")
        let s1 = sessRoot.appendingPathComponent("s1.jsonl")
        try Data("s1\n".utf8).write(to: s1)
        try archive1.save(t1, key: firstScope, ephemeral: false, sessionFile: s1.path, context: ws1.contextHint(for: firstScope, registry: regA))

        // 2) Starting a new conversation preserves firstScope and binds page A to a fresh UUID
        let secondScope = ws1.startNewConversation(registry: regA)
        #expect(secondScope != firstScope)
        #expect(UUID(uuidString: secondScope) != nil)
        var t2 = PiChatTranscript()
        t2.appendLocalUserMessage(displayText: "第二段新对话")
        let s2 = sessRoot.appendingPathComponent("s2.jsonl")
        try Data("s2\n".utf8).write(to: s2)
        try archive1.save(t2, key: secondScope, ephemeral: false, sessionFile: s2.path, context: ws1.contextHint(for: secondScope, registry: regA))

        // 3) Restarting app reloads the active binding (secondScope) AND keeps firstScope in history
        let archive2 = ConversationArchive(root: convRoot, sessionsRoot: sessRoot)
        let ws2 = TopicWorkspace(archive: archive2, isEphemeral: { false })
        ws2.update(regA, nativeTabGroup: nil)
        #expect(ws2.scopeID == secondScope)
        #expect(archive2.listConversations(ephemeral: false).count == 2)

        // 4) Switching to historical conversation from another page stays pinned across 5s Safari polls
        ws2.update(regB, nativeTabGroup: nil)
        let bScope = ws2.scopeID
        #expect(bScope != firstScope && bScope != secondScope)
        ws2.selectHistoricalConversation(firstScope, registry: regB)
        #expect(ws2.scopeID == firstScope && ws2.isViewingHistoricalOverride)
        // Context hint for historical override is nil so original URL of firstScope isn't overwritten by tabB!
        #expect(ws2.contextHint(for: firstScope, registry: regB) == nil)
        // Polling same tabB keeps historical override intact
        ws2.update(regB, nativeTabGroup: nil)
        #expect(ws2.scopeID == firstScope && ws2.isViewingHistoricalOverride)
        // Returning to current page or navigating away clears override
        ws2.returnToCurrentPage(registry: regB)
        #expect(ws2.scopeID == bScope && !ws2.isViewingHistoricalOverride)

        // 5) Native Safari Tab Group shares across tabs and survives restart after new chat
        ws2.update(regA, nativeTabGroup: "论文组")
        let groupScope1 = ws2.scopeID
        ws2.update(regB, nativeTabGroup: "论文组")
        #expect(ws2.scopeID == groupScope1)
        let groupScope2 = ws2.startNewConversation(registry: regB)
        #expect(groupScope2 != groupScope1)

        let archive3 = ConversationArchive(root: convRoot, sessionsRoot: sessRoot)
        let ws3 = TopicWorkspace(archive: archive3, isEphemeral: { false })
        ws3.update(regA, nativeTabGroup: "论文组")
        #expect(ws3.scopeID == groupScope2)
    }

    @Test func activeUserConversationSuppressesUnsolicitedProactiveIntro() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        let backend = PiRpcClient(preferences: CompanionPreferences(defaults: defaults), conversations: ConversationArchive(root: folder))
        backend.disableChildLaunch = true
        defer { backend.stop() }
        #expect(!backend.hasActiveUserConversation)
        backend.seedFixtureTranscript { $0.appendPreparedAssistant(text: "初次导读", model: "GPT-6.1 Terra", id: "intro-1") }
        #expect(!backend.hasActiveUserConversation)
        backend.seedFixtureTranscript { $0.appendLocalUserMessage(displayText: "帮我分析一下") }
        #expect(backend.hasActiveUserConversation)
    }

    @Test func newConversationStaysPinnedOnDuplicateTabsAndAllowsFreshProactiveIntro() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-dupnew-" + UUID().uuidString)
        let convRoot = base.appendingPathComponent("conversations")
        defer { try? FileManager.default.removeItem(at: base) }
        let archive = ConversationArchive(root: convRoot)
        let ws = TopicWorkspace(archive: archive, isEphemeral: { false })

        let dup1 = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Live App", url: "https://example.org/geo", isActive: true)
        let dup2 = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "Live App", url: "https://example.org/geo", isActive: false)
        var regDup = SafariTabRegistry()
        _ = regDup.update(from: SafariWorkspaceSnapshot(capturedAt: Date(), source: .appleEventsMetadataOnly, windows: [SafariWindowMetadata(id: 1, name: "Live App", tabs: [dup1, dup2])]))
        ws.update(regDup, nativeTabGroup: nil)
        let initialScope = ws.scopeID

        let freshScope = ws.startNewConversation(registry: regDup)
        #expect(freshScope != initialScope)
        #expect(ws.scopeID == freshScope)

        // Fresh scope yields a distinct proactive gate key so opening a new conversation auto-generates a fresh intro!
        let oldKey = ProactiveLearningGate.pageKey(scope: initialScope, url: dup1.url)
        let newKey = ProactiveLearningGate.pageKey(scope: freshScope, url: dup1.url)
        #expect(oldKey != nil && newKey != nil && oldKey != newKey)

        // Subsequent 5s Safari polls on the same duplicate tab MUST stay on freshScope (never revert!)
        ws.update(regDup, nativeTabGroup: nil)
        #expect(ws.scopeID == freshScope)
        #expect(!ws.isViewingHistoricalOverride)

        // Navigating to a different page clears the explicit pin and allows normal scope resolution
        var regOther = SafariTabRegistry()
        _ = regOther.updateActiveTab(SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Other", url: "https://example.org/other", isActive: true))
        ws.update(regOther, nativeTabGroup: nil)
        #expect(ws.scopeID != freshScope)
    }

    @Test func physicalTabIdentityIsolatesDuplicateURLsSurvivesReorderAndNavigationAndRetiresOnCloseOrRestart() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-phys-" + UUID().uuidString)
        let convRoot = base.appendingPathComponent("conversations")
        defer { try? FileManager.default.removeItem(at: base) }
        let archive = ConversationArchive(root: convRoot)
        let ws = TopicWorkspace(archive: archive, isEphemeral: { false })

        let gen1 = UUID().uuidString
        let physA = SafariPhysicalTabID(launchGeneration: gen1, profileID: "default", tabID: 501)
        let physB = SafariPhysicalTabID(launchGeneration: gen1, profileID: "default", tabID: 502)
        let liveBoth = (launchGeneration: gen1, profileID: "default", tabIDs: Set([501, 502]))

        // Duplicate URL open in two distinct physical tabs
        var regA = SafariTabRegistry()
        let tabA = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Doc", url: "https://example.org/doc", isActive: true)
        let tabB = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "Doc", url: "https://example.org/doc", isActive: false)
        _ = regA.update(from: SafariWorkspaceSnapshot(capturedAt: Date(), source: .appleEventsMetadataOnly, windows: [SafariWindowMetadata(id: 1, name: "Doc", tabs: [tabA, tabB])]))

        ws.update(regA, nativeTabGroup: nil, physicalTab: physA, livePhysicalTabs: liveBoth)
        let scopeA = ws.scopeID

        var regB = SafariTabRegistry()
        let tabAInactive = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Doc", url: "https://example.org/doc", isActive: false)
        let tabBActive = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "Doc", url: "https://example.org/doc", isActive: true)
        _ = regB.update(from: SafariWorkspaceSnapshot(capturedAt: Date(), source: .appleEventsMetadataOnly, windows: [SafariWindowMetadata(id: 1, name: "Doc", tabs: [tabAInactive, tabBActive])]))

        ws.update(regB, nativeTabGroup: nil, physicalTab: physB, livePhysicalTabs: liveBoth)
        let scopeB = ws.scopeID
        #expect(scopeA != scopeB)
        #expect(ws.scopeForPhysicalTab(physA) == scopeA)
        #expect(ws.scopeForPhysicalTab(physB) == scopeB)

        // Tab reorder: physA moves from tabIndex 1 -> tabIndex 5 -> STILL keeps scopeA!
        var regAReordered = SafariTabRegistry()
        _ = regAReordered.updateActiveTab(SafariTabMetadata(id: "1:5", windowId: 1, tabIndex: 5, title: "Doc", url: "https://example.org/doc", isActive: true))
        ws.update(regAReordered, nativeTabGroup: nil, physicalTab: physA, livePhysicalTabs: liveBoth)
        #expect(ws.scopeID == scopeA)

        // Same-tab navigation inside physA to a new URL -> STILL keeps scopeA!
        var regANavigated = SafariTabRegistry()
        _ = regANavigated.updateActiveTab(SafariTabMetadata(id: "1:5", windowId: 1, tabIndex: 5, title: "Next Page", url: "https://example.org/next-chapter", isActive: true))
        ws.update(regANavigated, nativeTabGroup: nil, physicalTab: physA, livePhysicalTabs: liveBoth)
        #expect(ws.scopeID == scopeA)

        // Another profile's generation/inventory must not retire A or B.
        ws.reconcileLivePhysicalTabs(launchGeneration: UUID().uuidString, profileID: "other-profile", liveTabIDs: [])
        #expect(ws.scopeForPhysicalTab(physA) == scopeA)
        #expect(ws.scopeForPhysicalTab(physB) == scopeB)

        // A legacy research URL link must not authorize an independent physical duplicate.
        ws.linkOpenedTab(sourceTab: regANavigated.activeTab, sourceScope: scopeA, openedWindowID: 1, openedTabIndex: 6, openedURL: tabA.url, registry: regANavigated)
        let physC = SafariPhysicalTabID(launchGeneration: gen1, profileID: "default", tabID: 503)
        ws.update(regB, physicalTab: physC, livePhysicalTabs: (gen1, "default", Set([501, 502, 503])))
        #expect(ws.scopeID != scopeA)
        #expect(ws.scopeID != scopeB)

        // Closing physB retires its live physical-tab binding
        let liveOnlyA = (launchGeneration: gen1, profileID: "default", tabIDs: Set([501]))
        ws.update(regANavigated, nativeTabGroup: nil, physicalTab: physA, livePhysicalTabs: liveOnlyA)
        #expect(ws.scopeForPhysicalTab(physB) == nil)
        #expect(ws.scopeForPhysicalTab(physA) == scopeA)

        // Safari restart (new launchGeneration with recycled tabID 501) clears old bindings
        let gen2 = UUID().uuidString
        let physRecycled = SafariPhysicalTabID(launchGeneration: gen2, profileID: "default", tabID: 501)
        var regNewSession = SafariTabRegistry()
        _ = regNewSession.updateActiveTab(SafariTabMetadata(id: "2:1", windowId: 2, tabIndex: 1, title: "Fresh", url: "https://example.org/fresh", isActive: true))
        ws.update(regNewSession, nativeTabGroup: nil, physicalTab: physRecycled, livePhysicalTabs: (gen2, "default", Set([501])))
        #expect(ws.scopeForPhysicalTab(physA) == nil)
        #expect(ws.scopeID != scopeA)
    }

    @Test func extensionBridgeStagesQuotesToOriginScopeAndClosesOwnedTempTabsFailClosed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-extbridge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let bridge = SafariExtensionBridge(sharedDirectoryOverride: dir, enableNotifications: false)

        // 1) Fails closed when no state.json exists
        let noState = await bridge.closeOwnedTempTabs(scopeID: "scope-1")
        #expect(noState["ok"] as? Bool == false)

        // 2) Load fresh state.json & verify quote routing to originating background scope
        let gen = UUID().uuidString
        let now = Date()
        let snap = SafariExtensionSnapshot(
            updatedAt: now,
            launchGeneration: gen,
            profileID: "default",
            tabs: [
                SafariExtensionTab(tabID: 10, windowID: 1, index: 0, url: "https://example.org/origin", title: "Origin", active: true, pinned: false, incognito: false),
                SafariExtensionTab(tabID: 11, windowID: 1, index: 1, url: "https://example.org/temp", title: "Temp", active: false, pinned: false, incognito: false)
            ]
        )
        try JSONEncoder().encode(snap).write(to: dir.appendingPathComponent(SafariExtensionConfig.stateFileName), options: .atomic)
        #expect(bridge.reloadState(now: now) != nil)
        #expect(bridge.isExtensionConnected)

        let presentation = CompanionPresentation()
        var receivedCount = 0
        bridge.onQuoteReceipt = { _, attachment in
            receivedCount += 1
            // Simulate focus moved from originScope to "otherScope" before receipt arrived
            presentation.stage(attachment, forScope: "originScope", currentScope: "otherScope")
        }
        let receipt = SafariExtensionQuoteReceipt(
            capturedAt: now,
            physicalTab: SafariPhysicalTabID(launchGeneration: gen, profileID: "default", tabID: 10),
            url: "https://example.org/origin",
            title: "Origin",
            quote: "Verified right-click excerpt",
            isEditable: false,
            selectionVerified: true,
            documentID: "captured-document-1"
        )
        try JSONEncoder().encode(receipt).write(to: dir.appendingPathComponent(SafariExtensionConfig.pendingQuoteFileName), options: .atomic)
        bridge.claimPendingQuote(now: now)
        #expect(receivedCount == 1)
        // Current scope's draft stays clean!
        #expect(presentation.stagedAttachments.isEmpty)
        // Switching back to originScope delivers the deferred quote draft (never auto-sent!)
        let delivered = presentation.takeDeferredAttachments(forScope: "originScope")
        #expect(delivered.count == 1)
        #expect(presentation.takeDeferredAttachments(forScope: "originScope").isEmpty)

        // Unknown origin must not fall through to whichever conversation is displayed.
        #expect(!presentation.stage(delivered[0], forScope: nil, currentScope: "otherScope"))
        #expect(!presentation.stage(delivered[0], forScope: "", currentScope: "otherScope"))
        #expect(presentation.stagedAttachments.isEmpty)

        // URL/index matching is not cross-API identity proof, even with a fresh snapshot.
        #expect(bridge.matchActiveTab(tabIndex: 1, url: "https://example.org/origin", now: now) == nil)

        // Unsafe mutation commands are rejected before publishing any command file.
        #expect(await bridge.openOwnedTempTab(url: "https://example.org/temp", scopeID: "scope-1") == nil)
        let closeResult = await bridge.closeOwnedTempTabs(scopeID: "scope-1", requestedTabIDs: Set([10, 11]), now: now)
        #expect(closeResult["ok"] as? Bool == false)
        #expect(closeResult["closedCount"] as? Int == 0)
        let mutation = SafariExtensionCommand(action: .openOwnedTempTab, url: "https://example.org/temp")
        #expect(await bridge.sendCommand(mutation) == nil)
        let cmdFile = dir.appendingPathComponent(SafariExtensionConfig.pendingCommandFileName)
        #expect(!FileManager.default.fileExists(atPath: cmdFile.path))

        // Model-free file handshake only; not an extension/native messaging integration test.
        let responder = Task { @MainActor in
            for _ in 0..<40 {
                if let data = try? Data(contentsOf: cmdFile),
                   let cmd = try? JSONDecoder().decode(SafariExtensionCommand.self, from: data) {
                    try? FileManager.default.removeItem(at: cmdFile)
                    let res = SafariExtensionCommandResult(commandID: cmd.id, ok: true)
                    try? JSONEncoder().encode(res).write(to: dir.appendingPathComponent("command-result-\(cmd.id).json"), options: .atomic)
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        defer { responder.cancel() }
        let syncResult = await bridge.sendCommand(SafariExtensionCommand(action: .syncNow))
        #expect(syncResult?.ok == true)
        #expect(bridge.ownedTempTabCount == 0)
    }
}
