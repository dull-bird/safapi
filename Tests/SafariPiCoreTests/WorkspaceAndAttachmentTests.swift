import Foundation
import Testing
@testable import SafariPiCore

struct WorkspaceAndAttachmentTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-core-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func workspacePathPolicyAllowsValidTempDirAndRejectsForbiddenRoots() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let resolved = WorkspacePathPolicy.resolveWorkspaceRoot(dir.path)
        #expect(resolved != nil)
        #expect(WorkspacePathPolicy.resolveWorkspaceRoot("/") == nil)
        #expect(WorkspacePathPolicy.resolveWorkspaceRoot("/System") == nil)
        #expect(WorkspacePathPolicy.resolveWorkspaceRoot("/usr") == nil)
        #expect(WorkspacePathPolicy.resolveWorkspaceRoot("") == nil)
    }

    @Test func workspacePathPolicyBlocksTraversalAndSymlinkEscapes() throws {
        let ws = try makeTempDir()
        let outside = try makeTempDir()
        let staging = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: ws)
            try? FileManager.default.removeItem(at: outside)
            try? FileManager.default.removeItem(at: staging)
        }

        let insideFile = ws.appendingPathComponent("hello.txt")
        let outsideFile = outside.appendingPathComponent("secret.txt")
        let stagedFile = staging.appendingPathComponent("note.txt")
        try Data("hi".utf8).write(to: insideFile)
        try Data("secret".utf8).write(to: outsideFile)
        try Data("staged".utf8).write(to: stagedFile)

        let symlinkOut = ws.appendingPathComponent("link-out")
        try FileManager.default.createSymbolicLink(at: symlinkOut, withDestinationURL: outside)
        let danglingLink = ws.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(atPath: danglingLink.path, withDestinationPath: outside.appendingPathComponent("missing.txt").path)

        #expect((try? WorkspacePathPolicy.resolveContainedPath("hello.txt", root: ws).get().lastPathComponent) == "hello.txt")
        #expect((try? WorkspacePathPolicy.resolveContainedPath("newdir/created.txt", root: ws, allowMissingLeaf: true).get().lastPathComponent) == "created.txt")
        #expect((try? WorkspacePathPolicy.resolveContainedPath(ws.appendingPathComponent("sub/new.txt").path, root: ws, allowMissingLeaf: true).get().lastPathComponent) == "new.txt")

        let escapeRes = WorkspacePathPolicy.resolveContainedPath("../" + outsideFile.lastPathComponent, root: ws)
        if case .failure(.outsideWorkspace) = escapeRes {} else { Issue.record("Expected outsideWorkspace, got \(escapeRes)") }

        let symReadRes = WorkspacePathPolicy.resolveContainedPath("link-out/secret.txt", root: ws)
        if case .failure(.symlinkEscape) = symReadRes {} else { Issue.record("Expected symlinkEscape, got \(symReadRes)") }

        let symWriteRes = WorkspacePathPolicy.resolveContainedPath("link-out/new.txt", root: ws, allowMissingLeaf: true)
        if case .failure(.symlinkEscape) = symWriteRes {} else { Issue.record("Expected symlinkEscape, got \(symWriteRes)") }

        let danglingRes = WorkspacePathPolicy.resolveContainedPath("dangling", root: ws, allowMissingLeaf: true)
        if case .failure(.symlinkEscape) = danglingRes {} else { Issue.record("Expected dangling symlinkEscape, got \(danglingRes)") }

        // Read-only staged attachment exemption works even without a workspace root; write remains refused.
        let stagedRead = WorkspacePathPolicy.resolveContainedPath(stagedFile.path, root: nil, allowMissingLeaf: false, additionalReadRoots: [staging])
        #expect((try? stagedRead.get().lastPathComponent) == "note.txt")
        let stagedWrite = WorkspacePathPolicy.resolveContainedPath(stagedFile.path, root: ws, allowMissingLeaf: true, additionalReadRoots: [staging])
        if case .failure(.outsideWorkspace) = stagedWrite {} else { Issue.record("Expected outsideWorkspace for write into staging") }
    }

    @Test func derivedTabDetectorInheritsAdjacentNewTabsAndIgnoresUnrelated() {
        let tab1 = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Docs", url: "https://example.com/docs", host: "example.com", isActive: true)
        let tab2 = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "Unrelated", url: "https://news.example.org/", host: "news.example.org", isActive: false)
        let derived = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "Child", url: "https://example.com/child", host: "example.com", isActive: true)
        let shiftedTab2 = TrackedTabInfo(id: "1:3", windowId: 1, tabIndex: 3, title: "Unrelated", url: "https://news.example.org/", host: "news.example.org", isActive: false)

        let detected = DerivedTabDetector.detectNewDerivedTabs(
            previousTabs: [tab1, tab2],
            previousActiveTab: tab1,
            currentTabs: [tab1, derived, shiftedTab2],
            currentActiveTab: derived
        )
        #expect(detected.map(\.url) == ["https://example.com/child"])

        // Ignore blank start pages.
        let blankTab = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "New", url: "favorites://", host: "", isActive: true)
        #expect(DerivedTabDetector.detectNewDerivedTabs(
            previousTabs: [tab1],
            previousActiveTab: tab1,
            currentTabs: [tab1, blankTab],
            currentActiveTab: blankTab
        ).isEmpty)

        // Ignore bulk restores larger than maxBatchDelta.
        let bulk = (2...6).map { idx in
            TrackedTabInfo(id: "1:\(idx)", windowId: 1, tabIndex: idx, title: "T\(idx)", url: "https://example.com/\(idx)", host: "example.com", isActive: idx == 2)
        }
        #expect(DerivedTabDetector.detectNewDerivedTabs(
            previousTabs: [tab1],
            previousActiveTab: tab1,
            currentTabs: [tab1] + bulk,
            currentActiveTab: bulk.first
        ).isEmpty)
    }

    @Test func sameTabNavigationDetectorMatchesInPlaceLinkAndRejectsTabCloseShift() {
        let tab1 = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Article", url: "https://example.com/a", host: "example.com", isActive: true)
        let tab2 = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "Bilibili", url: "https://www.bilibili.com/video/BV1xx", host: "bilibili.com", isActive: false)

        // Same-tab link click: same window, same tabIndex, same tab count, brand-new URL.
        let navigated = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Detail", url: "https://github.com/org/repo", host: "github.com", isActive: true)
        #expect(DerivedTabDetector.detectSameTabNavigation(
            previousTabs: [tab1, tab2],
            previousActiveTab: tab1,
            currentTabs: [navigated, tab2],
            currentActiveTab: navigated
        )?.url == navigated.url)

        // Closing tab1 shifts tab2 into index 1: tab count drops AND URL was already in previousTabs -> MUST reject!
        let shiftedTab2 = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Bilibili", url: tab2.url, host: tab2.host, isActive: true)
        #expect(DerivedTabDetector.detectSameTabNavigation(
            previousTabs: [tab1, tab2],
            previousActiveTab: tab1,
            currentTabs: [shiftedTab2],
            currentActiveTab: shiftedTab2
        ) == nil)

        // Fragment-only change or start page must not trigger continuation.
        let hashOnly = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Article", url: "https://example.com/a#section2", host: "example.com", isActive: true)
        #expect(DerivedTabDetector.detectSameTabNavigation(
            previousTabs: [tab1, tab2],
            previousActiveTab: tab1,
            currentTabs: [hashOnly, tab2],
            currentActiveTab: hashOnly
        ) == nil)
        let startPage = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Favorites", url: "favorites://", host: "", isActive: true)
        #expect(DerivedTabDetector.detectSameTabNavigation(
            previousTabs: [tab1, tab2],
            previousActiveTab: tab1,
            currentTabs: [startPage, tab2],
            currentActiveTab: startPage
        ) == nil)
    }

    @Test func topicConversationsUnlinksSinglePageAndCountsMembers() {
        var topics = TopicConversations()
        let tabA = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "A", url: "https://a.example", host: "a.example", isActive: true)
        let tabB = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "B", url: "https://b.example", host: "b.example", isActive: false)
        let scope = UUID().uuidString
        topics.linkOpenedTab(sourceTab: tabA, sourceScope: scope, openedWindowID: 1, openedTabIndex: 2, openedURL: tabB.url)
        #expect(topics.linkedMemberCount(of: scope, in: [tabA, tabB]) == 2)
        topics.unlinkPage(tab: tabB)
        #expect(topics.linkedMemberCount(of: scope, in: [tabA, tabB]) == 1)
    }

    @Test func localFileAttachmentComposesXMLAndOmitsMiddleDots() {
        let file = LocalFileAttachment(
            id: "abc123",
            fileName: "architecture.md",
            stagedPath: "/tmp/ws/architecture.md",
            isInWorkspace: true,
            mimeType: "text/markdown",
            byteSize: 2048,
            kind: .document,
            lineCount: 42,
            extractedTextPreview: "# Title\nBody",
            textTruncated: false
        )
        let att = SafariContextAttachment.localFile(file)
        let summaryZh = att.summary(for: .zh)
        let summaryEn = att.summary(for: .en)
        #expect(summaryZh.kind == .file)
        #expect(summaryEn.kind == .file)
        #expect(!summaryZh.detail.contains("·") && !summaryZh.detail.contains("•"))
        #expect(!summaryEn.detail.contains("·") && !summaryEn.detail.contains("•"))

        let prompt = SafariContextComposer.composePrompt(userInput: "Summarize", attachments: [att], awarenessHeader: "[SafaPi Workspace: ws (~/ws)]")
        #expect(prompt.contains("<attached_files>"))
        #expect(prompt.contains("<attached_file>"))
        #expect(prompt.contains("name: architecture.md"))
        #expect(prompt.contains("in_workspace: true"))
        #expect(prompt.contains("<text_preview"))
    }

    @Test func rpcEncoderEmitsMediaOnlyWhenPresent() throws {
        let plain = try PiRpcEncoder.prompt(id: "1", message: "hello")
        let plainObj = try #require(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        #expect(plainObj["images"] == nil && plainObj["audio"] == nil)

        let media = try PiRpcEncoder.prompt(
            id: "2",
            message: "describe",
            images: [PromptImageBlock(data: "AAAA", mimeType: "image/png")],
            audio: [PromptAudioBlock(data: "BBBB", mimeType: "audio/wav")]
        )
        let mediaObj = try #require(JSONSerialization.jsonObject(with: media) as? [String: Any])
        let images = try #require(mediaObj["images"] as? [[String: Any]])
        let audio = try #require(mediaObj["audio"] as? [[String: Any]])
        #expect(images.count == 1 && images[0]["mimeType"] as? String == "image/png")
        #expect(audio.count == 1 && audio[0]["mimeType"] as? String == "audio/wav")
    }

    @Test func permissionModeSeparatesWorkspaceReadAndMutate() {
        #expect(AgentPermissionMode.askOnly.allows(operation: "workspace_list"))
        #expect(AgentPermissionMode.askOnly.allows(operation: "workspace_read"))
        #expect(AgentPermissionMode.askOnly.allows(operation: "workspace_search"))
        #expect(!AgentPermissionMode.askOnly.allows(operation: "workspace_write"))
        #expect(!AgentPermissionMode.askOnly.allows(operation: "workspace_edit"))
        #expect(!AgentPermissionMode.askOnly.allows(operation: "workspace_delete"))
        #expect(!AgentPermissionMode.askOnly.allows(operation: "workspace_run_command"))

        #expect(AgentPermissionMode.browserControl.allows(operation: "workspace_write"))
        #expect(AgentPermissionMode.browserControl.allows(operation: "workspace_edit"))
        #expect(AgentPermissionMode.browserControl.allows(operation: "workspace_delete"))
        #expect(AgentPermissionMode.browserControl.allows(operation: "workspace_run_command"))
        #expect(AgentPermissionMode.browserControl.allows(operation: "workspace_confirm_acp_tool"))
        #expect(!AgentPermissionMode.browserControl.allows(operation: "arbitrary_unknown_tool"))
    }
}
