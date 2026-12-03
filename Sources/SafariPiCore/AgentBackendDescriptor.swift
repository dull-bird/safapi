import Foundation

/// Wire protocol spoken between SafaPi's runtime host and the underlying agent backend.
public enum AgentBackendProtocol: String, Codable, Sendable {
    case piRpc
    case acp
}

/// Where SafaPi locates the executable CLI for a backend.
public enum BackendRuntimeSource: String, Codable, CaseIterable, Sendable, Identifiable {
    case system
    case managed
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "使用系统已有 CLI"
        case .managed: return "SafaPi 托管隔离安装"
        case .custom: return "手动指定路径"
        }
    }
}

/// Whether the spawned CLI reuses existing system credentials read-only or uses an isolated profile directory.
public enum BackendConfigIsolation: String, Codable, CaseIterable, Sendable, Identifiable {
    case sharedReadOnly
    case isolated

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sharedReadOnly: return "复用系统登录态（只读不改全局配置）"
        case .isolated: return "完全隔离配置目录（独立凭据与缓存）"
        }
    }
}

/// Optional npm package specification allowing SafaPi to install an isolated copy of the backend CLI.
public struct ManagedRuntimeInstallSpec: Equatable, Codable, Sendable {
    public let npmPackage: String
    public let binaryName: String

    public init(npmPackage: String, binaryName: String) {
        self.npmPackage = npmPackage
        self.binaryName = binaryName
    }
}

/// Supported CLI agent backends that SafaPi can connect to.
public enum AgentBackendKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case agy
    case pi
    case claude
    case codex
    case kimi

    public var id: String { rawValue }

    public var preset: AgentBackendPreset {
        switch self {
        case .agy:
            return AgentBackendPreset(
                kind: .agy,
                displayName: "AGY (Antigravity)",
                shortName: "AGY",
                protocolType: .acp,
                defaultProviderID: "antigravity",
                defaultModelID: "gemini-4-neon",
                defaultThinkingLevel: "high",
                candidateExecutables: ["agy"],
                acpArguments: ["acp", "--stdio", "--include-default-customizations=false"],
                managedInstall: nil
            )
        case .pi:
            return AgentBackendPreset(
                kind: .pi,
                displayName: "Pi",
                shortName: "Pi",
                protocolType: .piRpc,
                defaultProviderID: nil,
                defaultModelID: nil,
                defaultThinkingLevel: nil,
                candidateExecutables: ["pi"],
                acpArguments: [],
                managedInstall: ManagedRuntimeInstallSpec(
                    npmPackage: "@earendil-works/pi-coding-agent",
                    binaryName: "pi"
                )
            )
        case .claude:
            return AgentBackendPreset(
                kind: .claude,
                displayName: "Claude Code",
                shortName: "Claude",
                protocolType: .acp,
                defaultProviderID: "claude-acp",
                defaultModelID: "default",
                defaultThinkingLevel: "high",
                candidateExecutables: ["claude-agent-acp", "claude-code-acp"],
                acpArguments: [],
                managedInstall: ManagedRuntimeInstallSpec(
                    npmPackage: "@agentclientprotocol/claude-agent-acp",
                    binaryName: "claude-agent-acp"
                )
            )
        case .codex:
            return AgentBackendPreset(
                kind: .codex,
                displayName: "Codex",
                shortName: "Codex",
                protocolType: .acp,
                defaultProviderID: "codex-acp",
                defaultModelID: "default",
                defaultThinkingLevel: "high",
                candidateExecutables: ["codex-acp"],
                acpArguments: [],
                managedInstall: ManagedRuntimeInstallSpec(
                    npmPackage: "@agentclientprotocol/codex-acp",
                    binaryName: "codex-acp"
                )
            )
        case .kimi:
            return AgentBackendPreset(
                kind: .kimi,
                displayName: "Kimi CLI",
                shortName: "Kimi",
                protocolType: .acp,
                defaultProviderID: "kimi-acp",
                defaultModelID: "default",
                defaultThinkingLevel: "off",
                candidateExecutables: ["kimi"],
                acpArguments: ["acp"],
                managedInstall: ManagedRuntimeInstallSpec(
                    npmPackage: "@moonshot-ai/kimi-code",
                    binaryName: "kimi"
                )
            )
        }
    }

    public var displayName: String { preset.displayName }
    public var shortName: String { preset.shortName }
    public var protocolType: AgentBackendProtocol { preset.protocolType }
}

/// Static configuration preset describing how to launch and configure an agent backend.
public struct AgentBackendPreset: Equatable, Codable, Sendable, Identifiable {
    public let kind: AgentBackendKind
    public let displayName: String
    public let shortName: String
    public let protocolType: AgentBackendProtocol
    public let defaultProviderID: String?
    public let defaultModelID: String?
    public let defaultThinkingLevel: String?
    public let candidateExecutables: [String]
    public let acpArguments: [String]
    public let managedInstall: ManagedRuntimeInstallSpec?

    public var id: String { kind.rawValue }

    public init(
        kind: AgentBackendKind,
        displayName: String,
        shortName: String,
        protocolType: AgentBackendProtocol,
        defaultProviderID: String?,
        defaultModelID: String?,
        defaultThinkingLevel: String?,
        candidateExecutables: [String],
        acpArguments: [String],
        managedInstall: ManagedRuntimeInstallSpec? = nil
    ) {
        self.kind = kind
        self.displayName = displayName
        self.shortName = shortName
        self.protocolType = protocolType
        self.defaultProviderID = defaultProviderID
        self.defaultModelID = defaultModelID
        self.defaultThinkingLevel = defaultThinkingLevel
        self.candidateExecutables = candidateExecutables
        self.acpArguments = acpArguments
        self.managedInstall = managedInstall
    }
}

/// Isolated filesystem layout for SafaPi-managed backend installations and isolated config profiles.
public struct BackendRuntimePaths: Equatable, Sendable {
    public let rootDirectory: URL

    public static let `default` = BackendRuntimePaths(
        rootDirectory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SafariPi", isDirectory: true)
    )

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory.standardizedFileURL
    }

    public var runtimesRoot: URL {
        rootDirectory.appendingPathComponent("runtimes", isDirectory: true)
    }

    public var profilesRoot: URL {
        rootDirectory.appendingPathComponent("profiles", isDirectory: true)
    }

    public func managedDirectory(for kind: AgentBackendKind) -> URL {
        runtimesRoot.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    public func isolatedProfileDirectory(for kind: AgentBackendKind) -> URL {
        profilesRoot.appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    /// Locates the installed executable inside SafaPi's private prefix for `kind`, if present.
    public func managedBinaryPath(for kind: AgentBackendKind) -> String? {
        guard let spec = kind.preset.managedInstall else { return nil }
        let binDir = managedDirectory(for: kind).appendingPathComponent("node_modules/.bin", isDirectory: true)
        var candidates = [spec.binaryName]
        for exe in kind.preset.candidateExecutables where !candidates.contains(exe) {
            candidates.append(exe)
        }
        for name in candidates {
            let path = binDir.appendingPathComponent(name).path
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Reads the installed npm package version inside SafaPi's managed prefix, if available.
    public func managedPackageVersion(for kind: AgentBackendKind) -> String? {
        guard let spec = kind.preset.managedInstall else { return nil }
        let parts = spec.npmPackage.split(separator: "/").map(String.init)
        var pkgURL = managedDirectory(for: kind).appendingPathComponent("node_modules", isDirectory: true)
        for part in parts {
            pkgURL = pkgURL.appendingPathComponent(part, isDirectory: true)
        }
        let pkgJSON = pkgURL.appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: pkgJSON),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = obj["version"] as? String, !version.isEmpty else {
            return nil
        }
        return version
    }

    /// Computes environment variable overrides isolating credentials & config per backend when enabled.
    public func environmentOverrides(for kind: AgentBackendKind, isolation: BackendConfigIsolation) -> [String: String] {
        guard isolation == .isolated else { return [:] }
        let base = isolatedProfileDirectory(for: kind)
        let profilePath = base.path
        let xdgConfig = base.appendingPathComponent("xdg-config", isDirectory: true).path
        let xdgData = base.appendingPathComponent("xdg-data", isDirectory: true).path
        let xdgCache = base.appendingPathComponent("xdg-cache", isDirectory: true).path
        switch kind {
        case .pi:
            return ["PI_CODING_AGENT_DIR": profilePath]
        case .claude:
            return [
                "CLAUDE_CONFIG_DIR": profilePath,
                "XDG_CONFIG_HOME": xdgConfig,
                "XDG_DATA_HOME": xdgData
            ]
        case .codex:
            return [
                "CODEX_HOME": profilePath,
                "XDG_CONFIG_HOME": xdgConfig
            ]
        case .kimi:
            return [
                "KIMI_SHARE_DIR": profilePath,
                "XDG_CONFIG_HOME": xdgConfig,
                "XDG_DATA_HOME": xdgData
            ]
        case .agy:
            return [
                "XDG_CONFIG_HOME": xdgConfig,
                "XDG_DATA_HOME": xdgData,
                "XDG_CACHE_HOME": xdgCache
            ]
        }
    }

    /// Fail-closed containment check preventing deletions outside the intended parent directory.
    public func isSafeSubdirectory(_ child: URL, under parent: URL) -> Bool {
        let resolvedParent = parent.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedChild = child.resolvingSymlinksInPath().standardizedFileURL.path
        guard !resolvedParent.isEmpty, resolvedChild != resolvedParent else { return false }
        let prefix = resolvedParent.hasSuffix("/") ? resolvedParent : resolvedParent + "/"
        return resolvedChild.hasPrefix(prefix)
    }
}
