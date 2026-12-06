import AppKit
import Foundation
import SafariPiCore
import Testing
@testable import SafariPiApp

@MainActor
struct WorkspaceToolServiceTests {
    private func makeTempDir(_ prefix: String = "safapi-app-test-") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func conversationArchivePersistsWorkspaceFoldersAndDecodesLegacyIndex() throws {
        let root = try makeTempDir("safapi-arch-")
        let ws = try makeTempDir("safapi-ws-")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: ws)
        }

        // Write a legacy index.json without workspaceBindings or workspaceFolderPath
        let scopeID = UUID().uuidString
        let legacyJSON = """
        {"version":1,"records":{},"activeBindings":{"page:example.com/a":"\(scopeID)"}}
        """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(legacyJSON.utf8).write(to: root.appendingPathComponent("index.json"))

        let archive = ConversationArchive(root: root)
        #expect(archive.activeScope(forBinding: "page:example.com/a", ephemeral: false) == scopeID)
        try archive.setWorkspaceFolder(ws.path, for: scopeID, ephemeral: false)
        var transcript = PiChatTranscript()
        transcript.appendLocalUserMessage(displayText: "Inspect codebase", attachments: [])
        try archive.save(transcript, key: scopeID, ephemeral: false)

        // Reload fresh archive instance to simulate restart
        let reloaded = ConversationArchive(root: root)
        let canonicalWS = WorkspacePathPolicy.canonicalPath(forExisting: ws)
        #expect(reloaded.workspaceFolder(for: scopeID, ephemeral: false) == canonicalWS)
        #expect(reloaded.record(for: scopeID, ephemeral: false)?.workspaceFolderPath == canonicalWS)
    }

    @Test func workspaceToolsEnforceBoundariesModesAndConfirmations() async throws {
        let ws = try makeTempDir("safapi-tools-ws-")
        let outside = try makeTempDir("safapi-tools-out-")
        let attachmentsRoot = try makeTempDir("safapi-tools-att-")
        defer {
            try? FileManager.default.removeItem(at: ws)
            try? FileManager.default.removeItem(at: outside)
            try? FileManager.default.removeItem(at: attachmentsRoot)
        }

        let scope = UUID().uuidString
        let stagedDir = attachmentsRoot.appendingPathComponent(scope, isDirectory: true)
        try FileManager.default.createDirectory(at: stagedDir, withIntermediateDirectories: true)
        let stagedFile = stagedDir.appendingPathComponent("pasted-note.txt")
        try Data("staged-content".utf8).write(to: stagedFile)
        let outsideFile = outside.appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outsideFile)

        let service = WorkspaceToolService(attachmentsBaseDirectory: attachmentsRoot)

        // 1. Unbound conversation has zero workspace access, except reading its own staged attachment
        let unboundList = await service.handle(
            operation: "workspace_list", args: [:], scopeID: scope,
            workspaceRootPath: nil, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(unboundList["ok"] as? Bool == false)

        let unboundOutsideRead = await service.handle(
            operation: "workspace_read", args: ["path": outsideFile.path], scopeID: scope,
            workspaceRootPath: nil, permissionMode: .askOnly, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(unboundOutsideRead["ok"] as? Bool == false)

        let unboundStagedRead = await service.handle(
            operation: "workspace_read", args: ["path": stagedFile.path], scopeID: scope,
            workspaceRootPath: nil, permissionMode: .askOnly, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(unboundStagedRead["ok"] as? Bool == true)
        let stagedData = unboundStagedRead["data"] as? [String: Any]
        #expect((stagedData?["content"] as? String) == "staged-content")

        // 2. AskOnly permits read/search/list on bound folder, denies write
        let writeBlockedAsk = await service.handle(
            operation: "workspace_write", args: ["path": "a.txt", "content": "hi"], scopeID: scope,
            workspaceRootPath: ws.path, permissionMode: .askOnly, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(writeBlockedAsk["ok"] as? Bool == false)

        // 3. BrowserControl write + read + edit + search + list
        let writeOK = await service.handle(
            operation: "workspace_write", args: ["path": "src/hello.swift", "content": "let x = 1\nlet x2 = 1\n", "mode": "create_only"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(writeOK["ok"] as? Bool == true)

        let createDup = await service.handle(
            operation: "workspace_write", args: ["path": "src/hello.swift", "content": "x", "mode": "create_only"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(createDup["ok"] as? Bool == false)

        let editAmbiguous = await service.handle(
            operation: "workspace_edit", args: ["path": "src/hello.swift", "target": "= 1", "replacement": "= 2"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(editAmbiguous["ok"] as? Bool == false)

        let editUnique = await service.handle(
            operation: "workspace_edit", args: ["path": "src/hello.swift", "target": "let x = 1", "replacement": "let x = 42"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(editUnique["ok"] as? Bool == true)

        let searchOK = await service.handle(
            operation: "workspace_search", args: ["query": "42"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .askOnly, language: .en,
            requestConfirmation: { _, _ in true }
        )
        let matches = ((searchOK["data"] as? [String: Any])?["matches"] as? [[String: Any]]) ?? []
        #expect(matches.count == 1 && (matches[0]["path"] as? String) == "src/hello.swift")

        // 4. Delete confirmation denied vs approved, and root refused
        let deleteDenied = await service.handle(
            operation: "workspace_delete", args: ["path": "src/hello.swift"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in false }
        )
        #expect(deleteDenied["ok"] as? Bool == false)
        #expect(FileManager.default.fileExists(atPath: ws.appendingPathComponent("src/hello.swift").path))

        let deleteRootRefused = await service.handle(
            operation: "workspace_delete", args: ["path": "."],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        #expect(deleteRootRefused["ok"] as? Bool == false)

        // 5. Run command denied vs approved vs timedOut
        let cmdDenied = await service.handle(
            operation: "workspace_run_command", args: ["command": "echo hi"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in false }
        )
        #expect(cmdDenied["ok"] as? Bool == false)

        let cmdOK = await service.handle(
            operation: "workspace_run_command", args: ["command": "pwd && echo ok"],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        let cmdData = cmdOK["data"] as? [String: Any]
        #expect((cmdData?["exitCode"] as? Int) == 0)
        let stdoutText = (cmdData?["stdout"] as? String) ?? ""
        #expect(stdoutText.contains("ok"))

        let cmdTimeout = await service.handle(
            operation: "workspace_run_command", args: ["command": "sleep 3", "timeoutSeconds": 1],
            scopeID: scope, workspaceRootPath: ws.path, permissionMode: .browserControl, language: .en,
            requestConfirmation: { _, _ in true }
        )
        let timeoutData = cmdTimeout["data"] as? [String: Any]
        #expect(timeoutData?["timedOut"] as? Bool == true)
    }

    @Test func attachmentStagingSeparatesExternalAndWorkspaceFilesAndBuildsMedia() async throws {
        let ws = try makeTempDir("safapi-stage-ws-")
        let ext = try makeTempDir("safapi-stage-ext-")
        let stagingRoot = try makeTempDir("safapi-stage-root-")
        defer {
            try? FileManager.default.removeItem(at: ws)
            try? FileManager.default.removeItem(at: ext)
            try? FileManager.default.removeItem(at: stagingRoot)
        }

        let wsText = ws.appendingPathComponent("README.md")
        try Data("# Workspace Doc\nLine 2".utf8).write(to: wsText)

        let extText = ext.appendingPathComponent("notes.txt")
        try Data("External notes".utf8).write(to: extText)

        let scope = UUID().uuidString
        let staging = AttachmentStagingService(rootDirectory: stagingRoot)
        let staged = try await staging.stageFiles([wsText, extText], scopeID: scope, workspaceRoot: ws)
        #expect(staged.count == 2)
        #expect(staged[0].isInWorkspace == true)
        #expect(staged[0].stagedPath == WorkspacePathPolicy.canonicalPath(forExisting: wsText))
        #expect(staged[1].isInWorkspace == false)
        #expect(staged[1].stagedPath.hasPrefix(WorkspacePathPolicy.canonicalPath(forExisting: stagingRoot)!))
        #expect(staged[0].extractedTextPreview?.contains("Workspace Doc") == true)

        // Stage pasted NSImage
        let img = NSImage(size: NSSize(width: 24, height: 24))
        img.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 24, height: 24)).fill()
        img.unlockFocus()
        let imgAtt = try await staging.stagePastedImage(img, scopeID: scope)
        #expect(imgAtt.kind == .image && !imgAtt.previewImagePaths.isEmpty)

        let media = AttachmentStagingService.buildPromptMedia(from: [.localFile(imgAtt)], includeAudio: false)
        #expect(media.images.count == 1 && media.images[0].mimeType == "image/png")

        staging.removeAttachments(for: scope)
        #expect(!FileManager.default.fileExists(atPath: staging.scopeDirectory(for: scope).path))
    }
}
