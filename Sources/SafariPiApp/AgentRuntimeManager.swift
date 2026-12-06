import AppKit
import Foundation
import SafariPiCore

enum AgentRuntimeManagerError: Error, LocalizedError {
    case unsupportedManagedInstall(String)
    case npmNotFound
    case installFailed(String)
    case missingInstalledBinary(String)
    case unsafeDirectoryPath

    var errorDescription: String? {
        let lang = L10n.resolved()
        switch self {
        case .unsupportedManagedInstall(let name):
            return L10n.t("\(name) 需通过官方安装器安装，暂不支持 npm 托管安装。", "\(name) requires the official installer; npm managed install is not supported.", lang)
        case .npmNotFound:
            return L10n.t("未检测到 npm（请先安装 Node.js 20+，例如通过 Homebrew 安装 node）。", "npm not found (install Node.js 20+, e.g. via Homebrew).", lang)
        case .installFailed(let detail):
            return L10n.t("隔离安装未完成：\(detail)", "Isolated install failed: \(detail)", lang)
        case .missingInstalledBinary(let expected):
            return L10n.t("安装已完成，但未找到可执行文件：\(expected)", "Install finished, but binary was not found: \(expected)", lang)
        case .unsafeDirectoryPath:
            return L10n.t("目标目录路径校验未通过，已拒绝删除。", "Target directory failed safety validation.", lang)
        }
    }
}

/// Manages SafaPi-private isolated CLI installations (`runtimes/<backend>`) and isolated config directories (`profiles/<backend>`).
@MainActor
final class AgentRuntimeManager: ObservableObject {
    let runtimePaths: BackendRuntimePaths

    @Published private(set) var installingBackends: Set<AgentBackendKind> = []
    @Published private(set) var statusMessages: [AgentBackendKind: String] = [:]
    @Published private(set) var errorMessages: [AgentBackendKind: String] = [:]
    @Published private(set) var managedVersions: [AgentBackendKind: String] = [:]
    @Published private(set) var systemPaths: [AgentBackendKind: String] = [:]
    @Published private(set) var managedPaths: [AgentBackendKind: String] = [:]

    var onRuntimeChanged: (() -> Void)?

    init(runtimePaths: BackendRuntimePaths = .default) {
        self.runtimePaths = runtimePaths
        refreshStatus()
    }

    func refreshStatus() {
        var versions: [AgentBackendKind: String] = [:]
        var sys: [AgentBackendKind: String] = [:]
        var managed: [AgentBackendKind: String] = [:]
        for kind in AgentBackendKind.allCases {
            if let path = PiRpcClient.locateBackendBinary(for: kind) {
                sys[kind] = path
            }
            if let bin = runtimePaths.managedBinaryPath(for: kind) {
                managed[kind] = bin
                if let ver = runtimePaths.managedPackageVersion(for: kind) {
                    versions[kind] = ver
                }
            }
        }
        systemPaths = sys
        managedPaths = managed
        managedVersions = versions
    }

    func prepareIsolatedProfileDirectory(for kind: AgentBackendKind) throws -> URL {
        let dir = runtimePaths.isolatedProfileDirectory(for: kind)
        guard runtimePaths.isSafeSubdirectory(dir, under: runtimePaths.profilesRoot) else {
            throw AgentRuntimeManagerError.unsafeDirectoryPath
        }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for sub in ["xdg-config", "xdg-data", "xdg-cache"] {
            try fm.createDirectory(
                at: dir.appendingPathComponent(sub, isDirectory: true),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        return dir
    }

    func openIsolatedProfileDirectory(for kind: AgentBackendKind) {
        guard let dir = try? prepareIsolatedProfileDirectory(for: kind) else { return }
        NSWorkspace.shared.open(dir)
    }

    func resetIsolatedProfile(for kind: AgentBackendKind) throws {
        let dir = runtimePaths.isolatedProfileDirectory(for: kind)
        guard runtimePaths.isSafeSubdirectory(dir, under: runtimePaths.profilesRoot) else {
            throw AgentRuntimeManagerError.unsafeDirectoryPath
        }
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
        statusMessages[kind] = L10n.t("已清空隔离配置目录", "Cleared isolated profile directory", L10n.resolved())
        errorMessages.removeValue(forKey: kind)
    }

    func uninstall(_ kind: AgentBackendKind) throws {
        let dir = runtimePaths.managedDirectory(for: kind)
        guard runtimePaths.isSafeSubdirectory(dir, under: runtimePaths.runtimesRoot) else {
            throw AgentRuntimeManagerError.unsafeDirectoryPath
        }
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
        statusMessages[kind] = L10n.t("已卸载托管版本", "Uninstalled managed runtime", L10n.resolved())
        errorMessages.removeValue(forKey: kind)
        refreshStatus()
        onRuntimeChanged?()
    }

    @discardableResult
    func installOrUpdate(_ kind: AgentBackendKind) async throws -> String {
        guard let spec = kind.preset.managedInstall else {
            let err = AgentRuntimeManagerError.unsupportedManagedInstall(kind.displayName)
            errorMessages[kind] = err.localizedDescription
            throw err
        }
        guard let npmPath = Self.locateNpmExecutable() else {
            let err = AgentRuntimeManagerError.npmNotFound
            errorMessages[kind] = err.localizedDescription
            throw err
        }
        let prefixDir = runtimePaths.managedDirectory(for: kind)
        guard runtimePaths.isSafeSubdirectory(prefixDir, under: runtimePaths.runtimesRoot) else {
            throw AgentRuntimeManagerError.unsafeDirectoryPath
        }

        installingBackends.insert(kind)
        errorMessages.removeValue(forKey: kind)
        statusMessages[kind] = L10n.t("正在准备隔离目录并安装 \(spec.npmPackage)…", "Preparing isolated directory and installing \(spec.npmPackage)…", L10n.resolved())
        defer { installingBackends.remove(kind) }

        try FileManager.default.createDirectory(
            at: prefixDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let env = Self.buildNpmEnvironment(npmPath: npmPath)
        let prefixPath = prefixDir.path
        let packageSpec = "\(spec.npmPackage)@latest"

        do {
            try await Self.runNpmInstall(
                npmPath: npmPath,
                prefixPath: prefixPath,
                packageSpec: packageSpec,
                environment: env
            )
            refreshStatus()
            guard let installedBin = runtimePaths.managedBinaryPath(for: kind) else {
                let err = AgentRuntimeManagerError.missingInstalledBinary(spec.binaryName)
                errorMessages[kind] = err.localizedDescription
                throw err
            }
            let lang = L10n.resolved()
            let versionLabel = managedVersions[kind].map { "v\($0)" } ?? L10n.t("最新版本", "latest", lang)
            statusMessages[kind] = L10n.t("已隔离安装 \(versionLabel)", "Installed isolated \(versionLabel)", lang)
            onRuntimeChanged?()
            return installedBin
        } catch {
            if error is CancellationError {
                statusMessages[kind] = L10n.t("安装已取消", "Installation cancelled", L10n.resolved())
            } else {
                errorMessages[kind] = error.localizedDescription
                statusMessages[kind] = ""
            }
            throw error
        }
    }

    nonisolated static func locateNpmExecutable() -> String? {
        PiRpcClient.locateExecutable(named: "npm")
    }

    nonisolated static func buildNpmEnvironment(npmPath: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let npmDir = URL(fileURLWithPath: npmPath).deletingLastPathComponent().path
        let preferred = [npmDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let existing = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        var merged: [String] = []
        var seen = Set<String>()
        for dir in preferred + existing where !dir.isEmpty && !seen.contains(dir) {
            seen.insert(dir)
            merged.append(dir)
        }
        env["PATH"] = merged.joined(separator: ":")
        return env
    }

    nonisolated private static func runNpmInstall(
        npmPath: String,
        prefixPath: String,
        packageSpec: String,
        environment: [String: String]
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: npmPath)
            proc.arguments = [
                "install",
                "--prefix", prefixPath,
                "--no-audit",
                "--no-fund",
                "--omit=dev",
                packageSpec
            ]
            proc.currentDirectoryURL = URL(fileURLWithPath: prefixPath)
            proc.environment = environment

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            try proc.run()
            while proc.isRunning {
                do {
                    try await Task.sleep(for: .milliseconds(80))
                } catch {
                    proc.terminate()
                    throw CancellationError()
                }
            }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            if proc.terminationStatus != 0 {
                let stderr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let stdout = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let tail = (!stderr.isEmpty ? stderr : stdout)
                    .split(separator: "\n")
                    .suffix(4)
                    .joined(separator: " ")
                throw AgentRuntimeManagerError.installFailed(tail.isEmpty ? "exit \(proc.terminationStatus)" : String(tail.prefix(320)))
            }
        }.value
    }
}
