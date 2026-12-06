import Darwin
import Foundation

public enum WorkspacePathError: LocalizedError, Equatable, Sendable {
    case noWorkspaceBound
    case invalidPath(String)
    case forbiddenRoot(String)
    case notADirectory(String)
    case outsideWorkspace(String)
    case symlinkEscape(String)

    public var errorDescription: String? {
        switch self {
        case .noWorkspaceBound:
            return "当前会话尚未绑定本地工作区文件夹。"
        case .invalidPath(let path):
            return "无效路径：\(path)"
        case .forbiddenRoot(let path):
            return "不允许绑定系统敏感目录：\(path)"
        case .notADirectory(let path):
            return "目标不是有效文件夹：\(path)"
        case .outsideWorkspace(let path):
            return "路径超出已绑定工作区范围：\(path)"
        case .symlinkEscape(let path):
            return "路径通过符号链接越出允许范围：\(path)"
        }
    }
}

public enum WorkspacePathPolicy {
    private static let forbiddenCanonicalRoots: Set<String> = [
        "/",
        "/System",
        "/usr",
        "/bin",
        "/sbin",
        "/etc",
        "/private/etc",
        "/dev",
        "/private/var",
        "/Library/Keychains"
    ]

    public static func expandTilde(_ rawPath: String) -> String {
        (rawPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    public static func displayPath(_ rawPath: String) -> String {
        (rawPath as NSString).abbreviatingWithTildeInPath
    }

    public static func canonicalPath(forExisting url: URL) -> String? {
        canonicalPath(forExistingPath: url.path)
    }

    public static func canonicalPath(forExistingPath rawPath: String) -> String? {
        guard !rawPath.isEmpty, !rawPath.contains("\0") else { return nil }
        guard let resolved = Darwin.realpath(rawPath, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    public static func isForbiddenRoot(_ canonicalPath: String) -> Bool {
        if forbiddenCanonicalRoots.contains(canonicalPath) { return true }
        for prefix in ["/System", "/usr", "/bin", "/sbin", "/private/etc", "/dev", "/Library/Keychains"] {
            if canonicalPath == prefix || canonicalPath.hasPrefix(prefix + "/") {
                return true
            }
        }
        return false
    }

    public static func resolveWorkspaceRoot(_ rawPath: String) -> URL? {
        try? validateWorkspaceRoot(rawPath).get()
    }

    public static func validateWorkspaceRoot(_ rawPath: String) -> Result<URL, WorkspacePathError> {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else {
            return .failure(.invalidPath(rawPath))
        }
        let expanded = expandTilde(trimmed)
        guard let canonical = canonicalPath(forExistingPath: expanded) else {
            return .failure(.notADirectory(rawPath))
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical, isDirectory: &isDir), isDir.boolValue else {
            return .failure(.notADirectory(rawPath))
        }
        if isForbiddenRoot(canonical) {
            return .failure(.forbiddenRoot(displayPath(canonical)))
        }
        return .success(URL(fileURLWithPath: canonical, isDirectory: true))
    }

    public static func isPath(_ candidate: String, inside canonicalRoot: String) -> Bool {
        if canonicalRoot == "/" {
            return candidate.hasPrefix("/")
        }
        return candidate == canonicalRoot || candidate.hasPrefix(canonicalRoot + "/")
    }

    public static func resolveContainedPath(
        _ rawPath: String,
        root: URL?,
        allowMissingLeaf: Bool = false,
        additionalReadRoots: [URL] = []
    ) -> Result<URL, WorkspacePathError> {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else {
            return .failure(.invalidPath(rawPath))
        }

        var allowedRoots: [String] = []
        var canonicalPrimaryRoot: String?
        if let root {
            switch validateWorkspaceRoot(root.path) {
            case .success(let validRoot):
                canonicalPrimaryRoot = validRoot.path
                allowedRoots.append(validRoot.path)
            case .failure(let err):
                return .failure(err)
            }
        }

        if !allowMissingLeaf {
            for extra in additionalReadRoots {
                if let canonicalExtra = canonicalPath(forExisting: extra) {
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: canonicalExtra, isDirectory: &isDir), isDir.boolValue {
                        allowedRoots.append(canonicalExtra)
                    }
                }
            }
        }

        guard !allowedRoots.isEmpty else {
            return .failure(.noWorkspaceBound)
        }

        let expanded = expandTilde(trimmed)
        let candidateRawPath: String
        if expanded.hasPrefix("/") {
            candidateRawPath = expanded
        } else if let canonicalPrimaryRoot {
            candidateRawPath = (canonicalPrimaryRoot as NSString).appendingPathComponent(expanded)
        } else {
            return .failure(.noWorkspaceBound)
        }

        let lexicalCheck = (candidateRawPath as NSString).standardizingPath
        let rawStayedInside = allowedRoots.contains { isPath(lexicalCheck, inside: $0) }

        // Walk components in POSIX order, resolving symlinks whenever an intermediate node is a symlink.
        let parts = candidateRawPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var current = "/"
        var sawSymlinkEscape = false

        for part in parts {
            if part == "." { continue }
            if part == ".." {
                if let resolvedCurrent = canonicalPath(forExistingPath: current) {
                    current = resolvedCurrent
                }
                if current != "/" {
                    current = (current as NSString).deletingLastPathComponent
                    if current.isEmpty { current = "/" }
                }
                continue
            }
            let next = current == "/" ? "/\(part)" : "\(current)/\(part)"
            var st = stat()
            if lstat(next, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFLNK {
                    guard let target = canonicalPath(forExistingPath: next) else {
                        return .failure(.symlinkEscape(rawPath))
                    }
                    let symlinkAlreadyInAllowedRoot = allowedRoots.contains {
                        isPath(current, inside: $0) || isPath(next, inside: $0)
                    }
                    if symlinkAlreadyInAllowedRoot && !allowedRoots.contains(where: { isPath(target, inside: $0) }) {
                        sawSymlinkEscape = true
                    }
                    current = target
                } else {
                    current = next
                }
            } else {
                current = next
            }
        }

        var finalStat = stat()
        let leafExists = lstat(current, &finalStat) == 0
        if leafExists {
            guard let resolvedFinal = canonicalPath(forExistingPath: current) else {
                return .failure(.symlinkEscape(rawPath))
            }
            if allowedRoots.contains(where: { isPath(resolvedFinal, inside: $0) }) {
                return .success(URL(fileURLWithPath: resolvedFinal))
            }
            return .failure(sawSymlinkEscape || rawStayedInside ? .symlinkEscape(rawPath) : .outsideWorkspace(rawPath))
        }

        guard allowMissingLeaf else {
            if sawSymlinkEscape {
                return .failure(.symlinkEscape(rawPath))
            }
            if !allowedRoots.contains(where: { isPath(current, inside: $0) }) {
                return .failure(.outsideWorkspace(rawPath))
            }
            return .failure(.invalidPath(rawPath))
        }

        guard !sawSymlinkEscape, allowedRoots.contains(where: { isPath(current, inside: $0) }) else {
            return .failure(sawSymlinkEscape || rawStayedInside ? .symlinkEscape(rawPath) : .outsideWorkspace(rawPath))
        }
        return .success(URL(fileURLWithPath: current))
    }

    public static func relativePath(of url: URL, under root: URL) -> String {
        let canonicalTarget = canonicalPath(forExisting: url) ?? url.path
        let canonicalRoot = canonicalPath(forExisting: root) ?? root.path
        if canonicalTarget == canonicalRoot { return "." }
        let prefix = canonicalRoot == "/" ? "/" : canonicalRoot + "/"
        if canonicalTarget.hasPrefix(prefix) {
            return String(canonicalTarget.dropFirst(prefix.count))
        }
        return canonicalTarget
    }
}
