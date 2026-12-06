import Foundation
import SafariPiCore

@MainActor
final class WorkspaceToolService {
    nonisolated private static let skippedDirectoryNames: Set<String> = [
        ".git",
        "node_modules",
        ".build",
        ".swiftpm",
        "Pods",
        "DerivedData"
    ]
    nonisolated private static let maxWriteBytes = 524_288
    nonisolated private static let maxCommandOutputBytes = 32_768
    nonisolated private static let maxSearchFileBytes = 2_000_000

    let attachmentsBaseDirectory: URL

    init(
        attachmentsBaseDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SafariPi/attachments", isDirectory: true)
    ) {
        self.attachmentsBaseDirectory = attachmentsBaseDirectory
    }

    func attachmentsReadRoot(for scopeID: String) -> URL {
        attachmentsBaseDirectory.appendingPathComponent(Self.sanitizedScopeSegment(scopeID), isDirectory: true)
    }

    nonisolated static func sanitizedScopeSegment(_ scopeID: String) -> String {
        let cleaned = scopeID.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned == "standalone" || UUID(uuidString: cleaned) != nil {
            return cleaned
        }
        return "standalone"
    }

    func handle(
        operation: String,
        args: [String: Any],
        scopeID: String,
        workspaceRootPath: String?,
        permissionMode: AgentPermissionMode,
        language: ResolvedAppLanguage,
        requestConfirmation: @escaping (_ title: String, _ message: String) async -> Bool
    ) async -> [String: Any] {
        guard permissionMode.allows(operation: operation) else {
            return [
                "ok": false,
                "error": permissionMode.denialMessage(for: operation, language: language),
                "currentMode": permissionMode.rawValue,
                "requiredMode": AgentPermissionMode.requiredMode(for: operation).rawValue
            ]
        }

        let resolvedWorkspaceRoot: URL?
        if let rawRoot = workspaceRootPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRoot.isEmpty {
            resolvedWorkspaceRoot = WorkspacePathPolicy.resolveWorkspaceRoot(rawRoot)
        } else {
            resolvedWorkspaceRoot = nil
        }

        switch operation {
        case "workspace_list":
            return await handleList(args: args, root: resolvedWorkspaceRoot, language: language)
        case "workspace_read":
            return await handleRead(args: args, root: resolvedWorkspaceRoot, scopeID: scopeID, language: language)
        case "workspace_search":
            return await handleSearch(args: args, root: resolvedWorkspaceRoot, language: language)
        case "workspace_write":
            return handleWrite(args: args, root: resolvedWorkspaceRoot, language: language)
        case "workspace_edit":
            return handleEdit(args: args, root: resolvedWorkspaceRoot, language: language)
        case "workspace_delete":
            return await handleDelete(args: args, root: resolvedWorkspaceRoot, language: language, requestConfirmation: requestConfirmation)
        case "workspace_run_command":
            return await handleRunCommand(args: args, root: resolvedWorkspaceRoot, language: language, requestConfirmation: requestConfirmation)
        case "workspace_confirm_acp_tool":
            return await handleConfirmAcpTool(args: args, root: resolvedWorkspaceRoot, language: language, requestConfirmation: requestConfirmation)
        default:
            return ["ok": false, "error": "未知工作区操作：\(operation)"]
        }
    }

    private func handleList(args: [String: Any], root: URL?, language: ResolvedAppLanguage) async -> [String: Any] {
        guard let root else {
            return ["ok": false, "error": WorkspacePathError.noWorkspaceBound.errorDescription ?? "未绑定工作区"]
        }
        let targetRaw = (args["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetArg = (targetRaw?.isEmpty == false) ? targetRaw! : "."
        let depth = min(4, max(1, (args["depth"] as? Int) ?? (args["depth"] as? NSNumber)?.intValue ?? 2))
        let limit = min(200, max(1, (args["limit"] as? Int) ?? (args["limit"] as? NSNumber)?.intValue ?? 100))
        let includeHidden = (args["includeHidden"] as? Bool) ?? false

        let targetURL: URL
        switch WorkspacePathPolicy.resolveContainedPath(targetArg, root: root) {
        case .success(let url): targetURL = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir), isDir.boolValue else {
            return ["ok": false, "error": L10n.t("目标不是文件夹：\(targetArg)", "Target is not a directory: \(targetArg)", language)]
        }

        let payloadData = await Task.detached(priority: .userInitiated) {
            Self.performList(root: root, targetURL: targetURL, depth: depth, limit: limit, includeHidden: includeHidden)
        }.value
        return Self.decodeResponseData(payloadData)
    }

    nonisolated private static func performList(root: URL, targetURL: URL, depth: Int, limit: Int, includeHidden: Bool) -> Data? {
        let fm = FileManager.default
        var entries: [[String: Any]] = []
        var queue: [(url: URL, currentDepth: Int)] = [(targetURL, 0)]
        var truncated = false

        while !queue.isEmpty {
            let (dirURL, currentDepth) = queue.removeFirst()
            if currentDepth >= depth { continue }
            guard let children = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                options: []
            ) else {
                continue
            }
            let sorted = children.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for child in sorted {
                let name = child.lastPathComponent
                if !includeHidden && name.hasPrefix(".") { continue }
                if name == ".DS_Store" { continue }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                let childIsDir = values?.isDirectory ?? false
                let isSymlink = values?.isSymbolicLink ?? false
                if !includeHidden && childIsDir && skippedDirectoryNames.contains(name) { continue }
                if isSymlink {
                    if case .failure = WorkspacePathPolicy.resolveContainedPath(child.path, root: root) {
                        continue
                    }
                }

                let rel = WorkspacePathPolicy.relativePath(of: child, under: root)
                var item: [String: Any] = [
                    "path": rel,
                    "type": childIsDir ? "dir" : "file"
                ]
                if !childIsDir, let sz = values?.fileSize {
                    item["size"] = sz
                }
                entries.append(item)
                if entries.count >= limit {
                    truncated = true
                    break
                }
                if childIsDir && currentDepth + 1 < depth && !isSymlink {
                    queue.append((child, currentDepth + 1))
                }
            }
            if truncated { break }
        }

        return try? JSONSerialization.data(withJSONObject: [
            "ok": true,
            "data": [
                "workspaceRoot": WorkspacePathPolicy.displayPath(root.path),
                "basePath": WorkspacePathPolicy.relativePath(of: targetURL, under: root),
                "entries": entries,
                "truncated": truncated
            ]
        ])
    }

    private func handleRead(args: [String: Any], root: URL?, scopeID: String, language: ResolvedAppLanguage) async -> [String: Any] {
        guard let rawPath = args["path"] as? String else {
            return ["ok": false, "error": L10n.t("缺少 path 参数", "Missing path argument", language)]
        }
        let stagedRoot = attachmentsReadRoot(for: scopeID)
        let resolvedURL: URL
        switch WorkspacePathPolicy.resolveContainedPath(rawPath, root: root, allowMissingLeaf: false, additionalReadRoots: [stagedRoot]) {
        case .success(let url): resolvedURL = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return ["ok": false, "error": L10n.t("目标是文件夹，请改用 workspace_list。", "Target is a directory; use workspace_list instead.", language)]
        }

        let startLine = max(1, (args["startLine"] as? Int) ?? (args["startLine"] as? NSNumber)?.intValue ?? 1)
        let explicitEnd = (args["endLine"] as? Int) ?? (args["endLine"] as? NSNumber)?.intValue
        let maxChars = min(40_000, max(200, (args["maxChars"] as? Int) ?? (args["maxChars"] as? NSNumber)?.intValue ?? 16_000))

        let payloadData = await Task.detached(priority: .userInitiated) {
            Self.performRead(resolvedURL: resolvedURL, root: root, startLine: startLine, explicitEnd: explicitEnd, maxChars: maxChars, language: language)
        }.value
        return Self.decodeResponseData(payloadData)
    }

    nonisolated private static func performRead(
        resolvedURL: URL,
        root: URL?,
        startLine: Int,
        explicitEnd: Int?,
        maxChars: Int,
        language: ResolvedAppLanguage
    ) -> Data? {
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.path)
            let byteSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let displayPath: String = if let root, WorkspacePathPolicy.isPath(resolvedURL.path, inside: root.path) {
                WorkspacePathPolicy.relativePath(of: resolvedURL, under: root)
            } else {
                WorkspacePathPolicy.displayPath(resolvedURL.path)
            }

            let handle = try FileHandle(forReadingFrom: resolvedURL)
            defer { try? handle.close() }
            let probe = try handle.read(upToCount: 8_192) ?? Data()
            if probe.contains(0) {
                return try JSONSerialization.data(withJSONObject: [
                    "ok": true,
                    "data": [
                        "path": displayPath,
                        "binary": true,
                        "byteSize": byteSize,
                        "note": L10n.t("二进制或多媒体文件不支持文本按行读取。", "Binary or media file cannot be read as UTF-8 text.", language)
                    ]
                ])
            }

            try handle.seek(toOffset: 0)
            let rawData = try handle.read(upToCount: 2_000_000) ?? Data()
            guard let text = String(data: rawData, encoding: .utf8) else {
                return try JSONSerialization.data(withJSONObject: [
                    "ok": true,
                    "data": [
                        "path": displayPath,
                        "binary": true,
                        "byteSize": byteSize,
                        "note": L10n.t("非 UTF-8 编码文件。", "Non-UTF-8 file.", language)
                    ]
                ])
            }

            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let totalLines = lines.count
            let clampedStart = min(max(1, startLine), max(1, totalLines))
            let clampedEnd = explicitEnd.map { min(max(clampedStart, $0), max(1, totalLines)) } ?? totalLines
            let slice = totalLines == 0 ? [] : Array(lines[(clampedStart - 1)..<clampedEnd])
            var joined = slice.joined(separator: "\n")
            var truncated = byteSize > 2_000_000 || clampedEnd < totalLines
            if joined.count > maxChars {
                joined = String(joined.prefix(maxChars))
                truncated = true
            }
            return try JSONSerialization.data(withJSONObject: [
                "ok": true,
                "data": [
                    "path": displayPath,
                    "binary": false,
                    "startLine": clampedStart,
                    "endLine": clampedEnd,
                    "totalLines": totalLines,
                    "truncated": truncated,
                    "content": joined
                ]
            ])
        } catch {
            return try? JSONSerialization.data(withJSONObject: ["ok": false, "error": error.localizedDescription])
        }
    }

    private func handleSearch(args: [String: Any], root: URL?, language: ResolvedAppLanguage) async -> [String: Any] {
        guard let root else {
            return ["ok": false, "error": WorkspacePathError.noWorkspaceBound.errorDescription ?? "未绑定工作区"]
        }
        guard let query = (args["query"] as? String), !query.isEmpty else {
            return ["ok": false, "error": L10n.t("缺少 query 参数", "Missing query argument", language)]
        }
        let targetRaw = (args["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetArg = (targetRaw?.isEmpty == false) ? targetRaw! : "."
        let isRegex = (args["isRegex"] as? Bool) ?? false
        let caseSensitive = (args["caseSensitive"] as? Bool) ?? false
        let limit = min(50, max(1, (args["limit"] as? Int) ?? (args["limit"] as? NSNumber)?.intValue ?? 25))

        let searchTarget: URL
        switch WorkspacePathPolicy.resolveContainedPath(targetArg, root: root) {
        case .success(let url): searchTarget = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }

        if isRegex {
            do {
                let opts: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
                _ = try NSRegularExpression(pattern: query, options: opts)
            } catch {
                return ["ok": false, "error": L10n.t("正则表达式无效：\(error.localizedDescription)", "Invalid regex: \(error.localizedDescription)", language)]
            }
        }

        let payloadData = await Task.detached(priority: .userInitiated) {
            Self.performSearch(root: root, searchTarget: searchTarget, query: query, isRegex: isRegex, caseSensitive: caseSensitive, limit: limit)
        }.value
        return Self.decodeResponseData(payloadData)
    }

    nonisolated private static func performSearch(
        root: URL,
        searchTarget: URL,
        query: String,
        isRegex: Bool,
        caseSensitive: Bool,
        limit: Int
    ) -> Data? {
        let regex: NSRegularExpression? = isRegex
            ? try? NSRegularExpression(pattern: query, options: caseSensitive ? [] : [.caseInsensitive])
            : nil

        let fm = FileManager.default
        var matches: [[String: Any]] = []
        var filesScanned = 0

        func scanFile(_ fileURL: URL) {
            guard matches.count < limit, filesScanned < 2_500 else { return }
            guard let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
                  let size = (attrs[.size] as? NSNumber)?.intValue,
                  size > 0, size <= maxSearchFileBytes else { return }
            guard let handle = try? FileHandle(forReadingFrom: fileURL),
                  let probe = try? handle.read(upToCount: 4096),
                  !probe.contains(0) else {
                return
            }
            try? handle.close()
            guard let data = try? Data(contentsOf: fileURL),
                  let content = String(data: data, encoding: .utf8) else { return }
            filesScanned += 1

            let rel = WorkspacePathPolicy.relativePath(of: fileURL, under: root)
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
            for (idx, lineSub) in lines.enumerated() {
                if matches.count >= limit { break }
                let line = String(lineSub)
                let matched: Bool
                if let regex {
                    let range = NSRange(line.startIndex..<line.endIndex, in: line)
                    matched = regex.firstMatch(in: line, options: [], range: range) != nil
                } else if caseSensitive {
                    matched = line.contains(query)
                } else {
                    matched = line.localizedCaseInsensitiveContains(query)
                }
                if matched {
                    matches.append([
                        "path": rel,
                        "line": idx + 1,
                        "text": String(line.prefix(300))
                    ])
                }
            }
        }

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: searchTarget.path, isDirectory: &isDir), !isDir.boolValue {
            scanFile(searchTarget)
        } else if let enumerator = fm.enumerator(
            at: searchTarget,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        ) {
            while let item = enumerator.nextObject() as? URL {
                if matches.count >= limit || filesScanned >= 2_500 { break }
                let name = item.lastPathComponent
                if name.hasPrefix(".") || skippedDirectoryNames.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                let rv = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if rv?.isSymbolicLink == true {
                    if case .failure = WorkspacePathPolicy.resolveContainedPath(item.path, root: root) {
                        enumerator.skipDescendants()
                        continue
                    }
                }
                if rv?.isDirectory == false {
                    scanFile(item)
                }
            }
        }

        return try? JSONSerialization.data(withJSONObject: [
            "ok": true,
            "data": [
                "query": query,
                "matches": matches,
                "filesScanned": filesScanned,
                "truncated": matches.count >= limit
            ]
        ])
    }

    private func handleWrite(args: [String: Any], root: URL?, language: ResolvedAppLanguage) -> [String: Any] {
        guard let root else {
            return ["ok": false, "error": WorkspacePathError.noWorkspaceBound.errorDescription ?? "未绑定工作区"]
        }
        guard let rawPath = args["path"] as? String,
              let content = args["content"] as? String else {
            return ["ok": false, "error": L10n.t("缺少 path 或 content 参数", "Missing path or content argument", language)]
        }
        guard content.utf8.count <= Self.maxWriteBytes else {
            return ["ok": false, "error": L10n.t("写入内容超过 512 KB 上限", "Write content exceeds 512 KB limit", language)]
        }

        let targetURL: URL
        switch WorkspacePathPolicy.resolveContainedPath(rawPath, root: root, allowMissingLeaf: true) {
        case .success(let url): targetURL = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: targetURL.path, isDirectory: &isDir)
        if exists && isDir.boolValue {
            return ["ok": false, "error": L10n.t("目标路径是文件夹，无法当作文件写入。", "Target path is a directory.", language)]
        }

        let mode = (args["mode"] as? String) ?? "overwrite"
        if mode == "create_only" && exists {
            return ["ok": false, "error": L10n.t("文件已存在且模式为 create_only。", "File already exists and mode is create_only.", language)]
        }

        do {
            let parent = targetURL.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            if case .failure(let err) = WorkspacePathPolicy.resolveContainedPath(parent.path, root: root) {
                return ["ok": false, "error": err.localizedDescription]
            }

            let dataToWrite = Data(content.utf8)
            if mode == "append" && exists {
                let existing = try Data(contentsOf: targetURL)
                try (existing + dataToWrite).write(to: targetURL, options: .atomic)
            } else {
                try dataToWrite.write(to: targetURL, options: .atomic)
            }

            let rel = WorkspacePathPolicy.relativePath(of: targetURL, under: root)
            return [
                "ok": true,
                "data": [
                    "path": rel,
                    "mode": mode,
                    "bytesWritten": dataToWrite.count
                ]
            ]
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    private func handleEdit(args: [String: Any], root: URL?, language: ResolvedAppLanguage) -> [String: Any] {
        guard let root else {
            return ["ok": false, "error": WorkspacePathError.noWorkspaceBound.errorDescription ?? "未绑定工作区"]
        }
        guard let rawPath = args["path"] as? String,
              let target = args["target"] as? String, !target.isEmpty,
              let replacement = args["replacement"] as? String else {
            return ["ok": false, "error": L10n.t("缺少 path、target 或 replacement 参数", "Missing path, target, or replacement argument", language)]
        }

        let targetURL: URL
        switch WorkspacePathPolicy.resolveContainedPath(rawPath, root: root, allowMissingLeaf: false) {
        case .success(let url): targetURL = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return ["ok": false, "error": L10n.t("目标不是可编辑文件。", "Target is not an editable file.", language)]
        }

        let replaceAll = (args["replaceAll"] as? Bool) ?? false
        do {
            let data = try Data(contentsOf: targetURL)
            guard !data.prefix(8192).contains(0), let original = String(data: data, encoding: .utf8) else {
                return ["ok": false, "error": L10n.t("非 UTF-8 文本文件，无法编辑。", "Non-UTF-8 file cannot be edited.", language)]
            }

            var matchCount = 0
            var searchStart = original.startIndex
            while let found = original.range(of: target, range: searchStart..<original.endIndex) {
                matchCount += 1
                searchStart = found.upperBound
            }
            guard matchCount > 0 else {
                return ["ok": false, "error": L10n.t("文件中未找到目标文本片段。", "Target text was not found in file.", language)]
            }
            if matchCount > 1 && !replaceAll {
                return ["ok": false, "error": L10n.t("目标文本在文件中出现 \(matchCount) 次；请补充更多上下文，或将 replaceAll 设为 true。", "Target matched \(matchCount) times; provide more context or set replaceAll=true.", language)]
            }

            let updated: String
            let appliedCount: Int
            if replaceAll {
                updated = original.replacingOccurrences(of: target, with: replacement)
                appliedCount = matchCount
            } else if let range = original.range(of: target) {
                updated = original.replacingCharacters(in: range, with: replacement)
                appliedCount = 1
            } else {
                updated = original
                appliedCount = 0
            }

            try Data(updated.utf8).write(to: targetURL, options: .atomic)
            let rel = WorkspacePathPolicy.relativePath(of: targetURL, under: root)
            return [
                "ok": true,
                "data": [
                    "path": rel,
                    "replacements": appliedCount,
                    "lineCount": updated.split(separator: "\n", omittingEmptySubsequences: false).count
                ]
            ]
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    private func handleDelete(
        args: [String: Any],
        root: URL?,
        language: ResolvedAppLanguage,
        requestConfirmation: @escaping (_ title: String, _ message: String) async -> Bool
    ) async -> [String: Any] {
        guard let root else {
            return ["ok": false, "error": WorkspacePathError.noWorkspaceBound.errorDescription ?? "未绑定工作区"]
        }
        guard let rawPath = args["path"] as? String else {
            return ["ok": false, "error": L10n.t("缺少 path 参数", "Missing path argument", language)]
        }

        let targetURL: URL
        switch WorkspacePathPolicy.resolveContainedPath(rawPath, root: root, allowMissingLeaf: false) {
        case .success(let url): targetURL = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }

        if targetURL.path == root.path {
            return ["ok": false, "error": L10n.t("禁止删除工作区根目录本身。", "Cannot delete the workspace root folder itself.", language)]
        }

        let rel = WorkspacePathPolicy.relativePath(of: targetURL, under: root)
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir)
        let kindLabel = isDir.boolValue
            ? L10n.t("文件夹", "Folder", language)
            : L10n.t("文件", "File", language)
        let reasonText = (args["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let title = L10n.t("确认移入废纸篓？", "Move to Trash?", language)
        var message = L10n.t("类型：\(kindLabel)\n路径：\(rel)", "Kind: \(kindLabel)\nPath: \(rel)", language)
        if !reasonText.isEmpty {
            message += L10n.t("\n说明：\(reasonText)", "\nReason: \(reasonText)", language)
        }

        let confirmed = await requestConfirmation(title, message)
        guard confirmed else {
            return ["ok": false, "error": L10n.t("用户取消了移入废纸篓操作。", "User declined moving item to Trash.", language)]
        }

        do {
            try FileManager.default.trashItem(at: targetURL, resultingItemURL: nil)
            return [
                "ok": true,
                "data": [
                    "deleted": true,
                    "trashed": true,
                    "path": rel
                ]
            ]
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    private func handleRunCommand(
        args: [String: Any],
        root: URL?,
        language: ResolvedAppLanguage,
        requestConfirmation: @escaping (_ title: String, _ message: String) async -> Bool
    ) async -> [String: Any] {
        guard let root else {
            return ["ok": false, "error": WorkspacePathError.noWorkspaceBound.errorDescription ?? "未绑定工作区"]
        }
        guard let command = (args["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !command.isEmpty else {
            return ["ok": false, "error": L10n.t("缺少 command 参数", "Missing command argument", language)]
        }

        let relCwdRaw = (args["relativeCwd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let relCwdArg = (relCwdRaw?.isEmpty == false) ? relCwdRaw! : "."
        let cwdURL: URL
        switch WorkspacePathPolicy.resolveContainedPath(relCwdArg, root: root, allowMissingLeaf: false) {
        case .success(let url): cwdURL = url
        case .failure(let err): return ["ok": false, "error": err.localizedDescription]
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwdURL.path, isDirectory: &isDir), isDir.boolValue else {
            return ["ok": false, "error": L10n.t("工作目录不是有效文件夹：\(relCwdArg)", "relativeCwd is not a directory: \(relCwdArg)", language)]
        }

        let timeoutSeconds = min(120, max(1, (args["timeoutSeconds"] as? Int) ?? (args["timeoutSeconds"] as? NSNumber)?.intValue ?? 30))
        let reasonText = (args["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let relDisplay = WorkspacePathPolicy.relativePath(of: cwdURL, under: root)

        let title = L10n.t("允许在工作区运行终端命令？", "Run terminal command in workspace?", language)
        var message = L10n.t(
            "目录：\(WorkspacePathPolicy.displayPath(root.path)) (\(relDisplay))\n命令：\n\(String(command.prefix(600)))\n超时：\(timeoutSeconds) 秒",
            "Directory: \(WorkspacePathPolicy.displayPath(root.path)) (\(relDisplay))\nCommand:\n\(String(command.prefix(600)))\nTimeout: \(timeoutSeconds)s",
            language
        )
        if !reasonText.isEmpty {
            message += L10n.t("\n目的：\(reasonText)", "\nReason: \(reasonText)", language)
        }

        let confirmed = await requestConfirmation(title, message)
        guard confirmed else {
            return ["ok": false, "error": L10n.t("用户拒绝执行该终端命令。", "User declined executing command.", language)]
        }

        let payloadData = await Task.detached(priority: .userInitiated) {
            Self.performCommand(command: command, cwdURL: cwdURL, relDisplay: relDisplay, timeoutSeconds: timeoutSeconds)
        }.value
        return Self.decodeResponseData(payloadData)
    }

    nonisolated private static func performCommand(
        command: String,
        cwdURL: URL,
        relDisplay: String,
        timeoutSeconds: Int
    ) -> Data? {
        let started = Date()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = cwdURL
        process.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return try? JSONSerialization.data(withJSONObject: ["ok": false, "error": error.localizedDescription])
        }

        final class DataBox: @unchecked Sendable {
            var data = Data()
        }

        let cap = maxCommandOutputBytes
        let outBox = DataBox()
        let errBox = DataBox()
        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = readBoundedPipe(outHandle, maxBytes: cap + 1)
            ioGroup.leave()
        }
        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = readBoundedPipe(errHandle, maxBytes: cap + 1)
            ioGroup.leave()
        }

        let doneSem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            process.waitUntilExit()
            doneSem.signal()
        }

        var timedOut = false
        if doneSem.wait(timeout: .now() + .seconds(timeoutSeconds)) == .timedOut {
            timedOut = true
            process.terminate()
            if doneSem.wait(timeout: .now() + .milliseconds(400)) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = doneSem.wait(timeout: .now() + .seconds(1))
            }
        }
        ioGroup.wait()

        var truncated = outBox.data.count > cap || errBox.data.count > cap
        let outSlice = outBox.data.prefix(cap)
        let remaining = max(0, cap - outSlice.count)
        let errSlice = errBox.data.prefix(min(cap, max(4096, remaining)))
        if errBox.data.count > errSlice.count { truncated = true }

        let stdoutText = String(decoding: outSlice, as: UTF8.self)
        let stderrText = String(decoding: errSlice, as: UTF8.self)
        let durationMs = max(0, Int(Date().timeIntervalSince(started) * 1000))

        return try? JSONSerialization.data(withJSONObject: [
            "ok": true,
            "data": [
                "exitCode": Int(process.terminationStatus),
                "timedOut": timedOut,
                "durationMs": durationMs,
                "cwd": relDisplay,
                "stdout": stdoutText,
                "stderr": stderrText,
                "truncated": truncated
            ]
        ])
    }

    nonisolated private static func readBoundedPipe(_ handle: FileHandle, maxBytes: Int) -> Data {
        var collected = Data()
        while collected.count < maxBytes {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            let remaining = maxBytes - collected.count
            collected.append(chunk.prefix(remaining))
        }
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
        }
        return collected
    }

    nonisolated private static func decodeResponseData(_ data: Data?) -> [String: Any] {
        guard let data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["ok": false, "error": "工作区响应序列化失败"]
        }
        return obj
    }

    private func handleConfirmAcpTool(
        args: [String: Any],
        root: URL?,
        language: ResolvedAppLanguage,
        requestConfirmation: @escaping (_ title: String, _ message: String) async -> Bool
    ) async -> [String: Any] {
        guard let root else {
            return ["ok": true, "data": ["allowed": false]]
        }
        let toolTitle = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Workspace Tool"
        let kind = (args["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "other"
        let locations = (args["locations"] as? [String]) ?? []
        let preview = (args["rawInputPreview"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let title = L10n.t("允许执行工作区操作？", "Allow workspace action?", language)
        var message = L10n.t(
            "工作区：\(WorkspacePathPolicy.displayPath(root.path))\n操作：\(toolTitle) (\(kind))",
            "Workspace: \(WorkspacePathPolicy.displayPath(root.path))\nAction: \(toolTitle) (\(kind))",
            language
        )
        if !locations.isEmpty {
            message += L10n.t("\n路径：\(locations.joined(separator: ", "))", "\nPaths: \(locations.joined(separator: ", "))", language)
        }
        if !preview.isEmpty {
            message += L10n.t("\n参数：\(preview)", "\nInput: \(preview)", language)
        }
        let allowed = await requestConfirmation(title, message)
        return ["ok": true, "data": ["allowed": allowed]]
    }
}
