import Foundation
import Testing
import SafariPiCore
@testable import SafariPiApp

@MainActor struct CompanionPreferencesTests {
    @Test func appOnlyDailyModelDefaultsToAgyNeonHighAndSeparatesPerBackendChoices() {
        let name = "SafaPiModelTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = CompanionPreferences(defaults: defaults)
        #expect(prefs.backendKind == .agy)
        #expect(prefs.chatModelChoice == .agyDaily)
        #expect(prefs.chatModelChoice?.runtimeArguments == ["--app-provider","antigravity","--app-model","gemini-4-neon","--app-thinking","high"])

        // Legacy Pi key does not override AGY default, and switching to Pi picks up legacy or Pi's own default (nil).
        let piChoice = CompanionModelChoice(provider: "openai", id: "gpt-4o", thinkingLevel: "high")
        defaults.set(try! JSONEncoder().encode(piChoice), forKey: "SafaPi.chatModelChoice")
        #expect(prefs.chatModelChoice == .agyDaily)
        prefs.backendKind = .pi
        #expect(prefs.chatModelChoice == piChoice)
        prefs.setModelChoice(nil, for: .pi)
        #expect(prefs.modelChoice(for: .pi) == nil)
        #expect(!prefs.hasCorruptModelChoice(for: .pi))

        // Corruption must fail closed without falling back to another provider.
        defaults.set(Data("invalid-json".utf8), forKey: "SafaPi.chatModelChoice.agy")
        prefs.backendKind = .agy
        #expect(prefs.chatModelChoice == nil)
        #expect(prefs.hasCorruptModelChoice(for: .agy))
        #expect(!CompanionModelChoice(provider: "bad\nprovider", id: "model", thinkingLevel: "xhigh").isValid)
        prefs.chatModelChoice = nil
        #expect(prefs.chatModelChoice == .agyDaily)
        #expect(!prefs.hasCorruptModelChoice(for: .agy))
    }
    @Test func retentionIsAppPrivateDefaultsTo30AndRejectsCorruptStoredValues() throws {
        let name = "SafaPiRetentionPrefs." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = CompanionPreferences(defaults: defaults)
        defaults.set("untouched", forKey: "unrelated.preference")
        #expect(try prefs.readChatRetentionPolicy() == .days(30))
        for policy in [try prefs.readChatRetentionPolicy(), .days(14), .forever] {
            try prefs.setChatRetentionPolicy(policy)
            #expect(try CompanionPreferences(defaults: defaults).readChatRetentionPolicy() == policy)
        }
        defaults.set(30, forKey: "SafaPi.chatRetentionPolicy")
        #expect(throws: (any Error).self) { try prefs.readChatRetentionPolicy() }
        defaults.set("v1:days:0", forKey: "SafaPi.chatRetentionPolicy")
        #expect(throws: (any Error).self) { try prefs.readChatRetentionPolicy() }
        #expect(throws: (any Error).self) { try prefs.setChatRetentionPolicy(.days(-1)) }
        #expect(defaults.string(forKey: "SafaPi.chatRetentionPolicy") == "v1:days:0")
        #expect(defaults.string(forKey: "unrelated.preference") == "untouched")
    }

    @Test func fontSizePersistsInAppPreferencesAndClampsAtLimits() {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = CompanionPreferences(defaults: defaults)
        #expect(prefs.chatFontSize == 14)
        #expect(prefs.interfaceFontFamily == .system)
        prefs.interfaceFontFamily = .serif
        #expect(CompanionPreferences(defaults: defaults).interfaceFontFamily == .serif)
        defaults.set("unknown", forKey: "SafaPi.fontFamily")
        #expect(prefs.interfaceFontFamily == .system)
        #expect(prefs.interfaceFontSize == 12)
        prefs.interfaceFontSize = 99; #expect(prefs.interfaceFontSize == 18)
        prefs.interfaceFontSize = .nan; #expect(prefs.interfaceFontSize == 12)
        prefs.chatFontSize += 1
        #expect(CompanionPreferences(defaults: defaults).chatFontSize == 15)
        prefs.chatFontSize = 99; #expect(prefs.chatFontSize == 24)
        prefs.chatFontSize = -1; #expect(prefs.chatFontSize == 11)
        prefs.chatFontSize = .nan; #expect(prefs.chatFontSize == 14)
    }

    @Test func runtimeSourceCustomPathAndConfigIsolationPersistAndResolveSeparately() throws {
        let suite = "SafaPiRuntimePrefs." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-pref-runtime-" + UUID().uuidString, isDirectory: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let prefs = CompanionPreferences(defaults: defaults)
        #expect(prefs.runtimeSource(for: .pi) == .system)
        #expect(prefs.configIsolation(for: .pi) == .sharedReadOnly)

        // AGY does not accept managed npm installs; stays on .system.
        prefs.setRuntimeSource(.managed, for: .agy)
        #expect(prefs.runtimeSource(for: .agy) == .system)

        prefs.setRuntimeSource(.managed, for: .pi)
        prefs.setConfigIsolation(.isolated, for: .pi)
        #expect(prefs.runtimeSource(for: .pi) == .managed)
        #expect(prefs.configIsolation(for: .pi) == .isolated)

        let paths = BackendRuntimePaths(rootDirectory: root)
        let managedBin = paths.managedDirectory(for: .pi).appendingPathComponent("node_modules/.bin/pi")
        try FileManager.default.createDirectory(at: managedBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho managed\n".write(to: managedBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: managedBin.path)
        #expect(PiRpcClient.resolveBinaryPath(for: .pi, paths: paths, preferences: prefs) == managedBin.path)

        let customBin = root.appendingPathComponent("custom-codex")
        try "#!/bin/sh\necho custom\n".write(to: customBin, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: customBin.path)
        prefs.setCustomBinaryPath(customBin.path, for: .codex)
        prefs.setRuntimeSource(.custom, for: .codex)
        #expect(PiRpcClient.resolveBinaryPath(for: .codex, paths: paths, preferences: prefs) == customBin.path)
    }

    @Test func switchingAwayFromUninstalledOrStoppedBackendRemainsUnlocked() async {
        let suite = "SafaPiSwitchUnlock." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-switch-unlock-" + UUID().uuidString, isDirectory: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let prefs = CompanionPreferences(defaults: defaults)
        let archive = ConversationArchive(root: root.appendingPathComponent("archive"))
        let runtimePaths = BackendRuntimePaths(rootDirectory: root.appendingPathComponent("runtime-root"))
        let client = PiRpcClient(preferences: prefs, conversations: archive, runtimePaths: runtimePaths)
        client.disableChildLaunch = true
        defer { client.stop() }

        await client.selectBackend(.claude)
        #expect(client.activeBackend == .claude)
        #expect(client.isSwitchingConversation)
        #expect(!client.mayChangeNativeConfiguration)
        #expect(client.maySwitchBackendOrRuntime)

        client.setRuntimeSource(.managed, for: .claude)
        client.setConfigIsolation(.isolated, for: .claude)
        #expect(client.runtimeSource(for: .claude) == .managed)
        #expect(client.configIsolation(for: .claude) == .isolated)

        await client.selectBackend(.agy)
        #expect(client.activeBackend == .agy)
        #expect(prefs.backendKind == .agy)
    }

    @Test func toggleShortcutAndUserHiddenPersistAndRecoverFromCorruption() {
        let suite = "SafaPiShortcutPrefs." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = CompanionPreferences(defaults: defaults)
        #expect(prefs.togglePanelShortcut == .defaultToggle)
        #expect(!prefs.isUserHidden)

        let custom = GlobalShortcut(
            keyCode: 40,
            carbonModifiers: GlobalShortcut.cmdModifier | GlobalShortcut.shiftModifier
        )
        prefs.togglePanelShortcut = custom
        prefs.isUserHidden = true
        #expect(CompanionPreferences(defaults: defaults).togglePanelShortcut == custom)
        #expect(CompanionPreferences(defaults: defaults).isUserHidden)

        // Invalid assignment is ignored; corrupt stored data falls back cleanly to defaultToggle.
        prefs.togglePanelShortcut = GlobalShortcut(keyCode: 12, carbonModifiers: GlobalShortcut.cmdModifier)
        #expect(prefs.togglePanelShortcut == custom)
        defaults.set(Data("broken-json".utf8), forKey: "SafaPi.togglePanelShortcut")
        #expect(prefs.togglePanelShortcut == .defaultToggle)

        let invalidEncoded = try! JSONEncoder().encode(GlobalShortcut(keyCode: 35, carbonModifiers: 0))
        defaults.set(invalidEncoded, forKey: "SafaPi.togglePanelShortcut")
        #expect(prefs.togglePanelShortcut == .defaultToggle)
    }
}
