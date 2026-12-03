import Foundation
import Testing
@testable import SafariPiCore

struct AgentBackendDescriptorTests {
    @Test func presetsExposeExpectedDefaultsAndProtocols() {
        #expect(AgentBackendKind.allCases == [.agy, .pi, .claude, .codex, .kimi])

        let agy = AgentBackendKind.agy.preset
        #expect(agy.protocolType == .acp)
        #expect(agy.defaultProviderID == "antigravity")
        #expect(agy.defaultModelID == "gemini-4-neon")
        #expect(agy.defaultThinkingLevel == "high")
        #expect(agy.candidateExecutables == ["agy"])
        #expect(agy.acpArguments == ["acp", "--stdio", "--include-default-customizations=false"])
        #expect(agy.managedInstall == nil)

        let pi = AgentBackendKind.pi.preset
        #expect(pi.protocolType == .piRpc)
        #expect(pi.defaultProviderID == nil)
        #expect(pi.defaultModelID == nil)
        #expect(pi.defaultThinkingLevel == nil)
        #expect(pi.candidateExecutables == ["pi"])
        #expect(pi.acpArguments.isEmpty)
        #expect(pi.managedInstall?.npmPackage == "@earendil-works/pi-coding-agent")

        #expect(AgentBackendKind.claude.protocolType == .acp)
        #expect(AgentBackendKind.claude.preset.managedInstall?.npmPackage == "@agentclientprotocol/claude-agent-acp")
        #expect(AgentBackendKind.codex.protocolType == .acp)
        #expect(AgentBackendKind.codex.preset.managedInstall?.npmPackage == "@agentclientprotocol/codex-acp")
        #expect(AgentBackendKind.kimi.protocolType == .acp)
        #expect(AgentBackendKind.kimi.preset.managedInstall?.npmPackage == "@moonshot-ai/kimi-code")
    }

    @Test func managedPathsVersionDetectionIsolationEnvAndSafeContainment() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-runtime-paths-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = BackendRuntimePaths(rootDirectory: root)

        let piManaged = paths.managedDirectory(for: .pi)
        let binDir = piManaged.appendingPathComponent("node_modules/.bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let bin = binDir.appendingPathComponent("pi")
        try "#!/bin/sh\necho ok\n".write(to: bin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)

        let pkgDir = piManaged.appendingPathComponent("node_modules/@earendil-works/pi-coding-agent", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        try "{\"version\":\"1.5.0\"}".write(to: pkgDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        #expect(paths.managedBinaryPath(for: .pi) == bin.path)
        #expect(paths.managedPackageVersion(for: .pi) == "1.5.0")
        #expect(paths.managedBinaryPath(for: .agy) == nil)

        #expect(paths.environmentOverrides(for: .pi, isolation: .sharedReadOnly).isEmpty)
        let isolatedPi = paths.environmentOverrides(for: .pi, isolation: .isolated)
        #expect(isolatedPi["PI_CODING_AGENT_DIR"] == paths.isolatedProfileDirectory(for: .pi).path)
        #expect(paths.environmentOverrides(for: .codex, isolation: .isolated)["CODEX_HOME"] == paths.isolatedProfileDirectory(for: .codex).path)
        #expect(paths.environmentOverrides(for: .claude, isolation: .isolated)["CLAUDE_CONFIG_DIR"] == paths.isolatedProfileDirectory(for: .claude).path)
        #expect(paths.environmentOverrides(for: .kimi, isolation: .isolated)["KIMI_SHARE_DIR"] == paths.isolatedProfileDirectory(for: .kimi).path)
        #expect(paths.environmentOverrides(for: .agy, isolation: .isolated)["XDG_CONFIG_HOME"] != nil)

        #expect(paths.isSafeSubdirectory(piManaged, under: paths.runtimesRoot))
        #expect(!paths.isSafeSubdirectory(paths.runtimesRoot, under: paths.runtimesRoot))
        #expect(!paths.isSafeSubdirectory(root.appendingPathComponent("other"), under: paths.runtimesRoot))
    }

    @Test func providerGroupsFormatAcpProvidersCleanly() {
        let models = [
            PiModelInfo(provider: "claude-acp", id: "default", name: "Claude"),
            PiModelInfo(provider: "codex-acp", id: "default", name: "Codex"),
            PiModelInfo(provider: "kimi-acp", id: "default", name: "Kimi"),
            PiModelInfo(provider: "antigravity", id: "gemini-4-neon", name: "Gemini 4 Neon"),
        ]
        let groups = PiModelProviderGroup.grouped(models, selectedProvider: "antigravity")
        #expect(groups.first?.provider == "antigravity")
        #expect(groups.first?.displayName == "AGY (Antigravity)")
        #expect(groups.first(where: { $0.provider == "claude-acp" })?.displayName == "Claude Code")
        #expect(groups.first(where: { $0.provider == "codex-acp" })?.displayName == "Codex")
        #expect(groups.first(where: { $0.provider == "kimi-acp" })?.displayName == "Kimi CLI")
    }
}
