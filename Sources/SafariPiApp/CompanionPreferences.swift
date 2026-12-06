import CoreGraphics
import Foundation
import SafariPiCore

struct CompanionModelChoice: Codable, Equatable {
    var provider: String
    var id: String
    var thinkingLevel: String
    static let agyDaily = Self(provider: "antigravity", id: "gemini-4-neon", thinkingLevel: "high")
    static let daily = agyDaily
    static func defaultChoice(for kind: AgentBackendKind) -> Self? {
        let p = kind.preset
        guard let provider = p.defaultProviderID,
              let id = p.defaultModelID,
              let thinking = p.defaultThinkingLevel else {
            return nil
        }
        return Self(provider: provider, id: id, thinkingLevel: thinking)
    }
    var isValid: Bool {
        !provider.isEmpty && provider.utf8.count <= 128 && !id.isEmpty && id.utf8.count <= 256 &&
        !(provider + id).unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) } &&
        ["off", "minimal", "low", "medium", "high", "xhigh", "max"].contains(thinkingLevel)
    }
    var runtimeArguments: [String] {
        ["--app-provider", provider, "--app-model", id, "--app-thinking", thinkingLevel]
    }
}

@MainActor
final class CompanionPreferences {
    private enum Keys {
        static let dockEdge = "SafariPi.dockEdge"
        static let preferredPanelWidth = "SafariPi.preferredPanelWidth"
        static let autoShrinkSafari = "SafariPi.autoShrinkSafari"
        static let autoSplitMaximize = "SafariPi.autoSplitMaximize"
        static let restoreSafariOnClose = "SafariPi.restoreSafariOnClose"
        static let autoAttachWhenSafariActivates = "SafariPi.autoAttachWhenSafariActivates"
        static let autoTrackTabs = "SafariPi.autoTrackTabs"
        static let autoStartPi = "SafariPi.autoStartPi"
        static let piWorkingDirectoryPath = "SafariPi.piWorkingDirectoryPath"
        static let piEphemeralSession = "SafariPi.piEphemeralSession"
        static let togglePanelShortcut = "SafaPi.togglePanelShortcut"
        static let isUserHidden = "SafaPi.isUserHidden"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var resolvedLanguage: ResolvedAppLanguage {
        L10n.resolved(defaults: defaults)
    }

    func readChatRetentionPolicy() throws -> ChatRetentionPolicy {
        let raw = defaults.object(forKey: "SafaPi.chatRetentionPolicy")
        guard raw == nil || raw is String else { throw ChatRetentionConfigurationError.invalidEncoding }
        return try ChatRetentionPolicy(preference: raw as? String)
    }

    func setChatRetentionPolicy(_ policy: ChatRetentionPolicy) throws {
        defaults.set(try policy.encodedPreference(), forKey: "SafaPi.chatRetentionPolicy")
    }

    var dockEdge: DockEdge {
        get {
            guard let raw = defaults.string(forKey: Keys.dockEdge),
                  let edge = DockEdge(rawValue: raw) else {
                return .right
            }
            return edge
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.dockEdge)
        }
    }

    var automaticPanelWidth: Bool {
        get { boolValue(forKey: "SafaPi.automaticPanelWidth", default: true) }
        set { defaults.set(newValue, forKey: "SafaPi.automaticPanelWidth") }
    }
    var preferredPanelWidth: CGFloat {
        get {
            let stored = defaults.double(forKey: Keys.preferredPanelWidth)
            return stored > 0 ? CGFloat(stored) : 390
        }
        set {
            defaults.set(Double(newValue), forKey: Keys.preferredPanelWidth)
        }
    }

    var autoShrinkSafari: Bool {
        get { boolValue(forKey: Keys.autoShrinkSafari, default: true) }
        set { defaults.set(newValue, forKey: Keys.autoShrinkSafari) }
    }

    var autoSplitMaximize: Bool {
        get { boolValue(forKey: Keys.autoSplitMaximize, default: true) }
        set { defaults.set(newValue, forKey: Keys.autoSplitMaximize) }
    }

    var restoreSafariOnClose: Bool {
        get { boolValue(forKey: Keys.restoreSafariOnClose, default: true) }
        set { defaults.set(newValue, forKey: Keys.restoreSafariOnClose) }
    }

    var autoAttachWhenSafariActivates: Bool {
        get { boolValue(forKey: Keys.autoAttachWhenSafariActivates, default: true) }
        set { defaults.set(newValue, forKey: Keys.autoAttachWhenSafariActivates) }
    }

    var autoTrackTabs: Bool {
        get { boolValue(forKey: Keys.autoTrackTabs, default: true) }
        set { defaults.set(newValue, forKey: Keys.autoTrackTabs) }
    }

    var autoStartPi: Bool {
        get { boolValue(forKey: Keys.autoStartPi, default: true) }
        set { defaults.set(newValue, forKey: Keys.autoStartPi) }
    }

    var piWorkingDirectoryPath: String {
        get {
            let stored = defaults.string(forKey: Keys.piWorkingDirectoryPath)
            if let stored, !stored.isEmpty {
                return stored
            }
            return FileManager.default.homeDirectoryForCurrentUser.path
        }
        set {
            defaults.set(newValue, forKey: Keys.piWorkingDirectoryPath)
        }
    }

    var deepAnalysisEnabled: Bool {
        get { boolValue(forKey: "SafaPi.deepAnalysisEnabled", default: true) }
        set { defaults.set(newValue, forKey: "SafaPi.deepAnalysisEnabled") }
    }

    var allowDraftFilling: Bool {
        get { boolValue(forKey: "SafariPi.allowDraftFilling", default: true) }
        set { defaults.set(newValue, forKey: "SafariPi.allowDraftFilling") }
    }

    var allowBrowserHistory: Bool {
        get { boolValue(forKey: "SafariPi.allowBrowserHistory", default: true) }
        set { defaults.set(newValue, forKey: "SafariPi.allowBrowserHistory") }
    }

    var autoPageContext: Bool {
        get { boolValue(forKey: "SafariPi.autoPageContext", default: true) }
        set { defaults.set(newValue, forKey: "SafariPi.autoPageContext") }
    }

    var agentPermissionMode: AgentPermissionMode {
        get { AgentPermissionMode.from(raw: defaults.string(forKey: "SafaPi.agentPermissionMode")) }
        set { defaults.set(newValue.rawValue, forKey: "SafaPi.agentPermissionMode") }
    }

    var chatFontSize: Double {
        get { ChatTypography.clamp(defaults.object(forKey: "SafaPi.chatFontSize") as? Double ?? ChatTypography.defaultSize) }
        set { defaults.set(ChatTypography.clamp(newValue), forKey: "SafaPi.chatFontSize") }
    }

    var interfaceFontSize: Double {
        get { let v = defaults.object(forKey: "SafaPi.uiFontSize") as? Double ?? 12; return v.isFinite ? min(18, max(10, v)) : 12 }
        set { defaults.set(newValue.isFinite ? min(18, max(10, newValue)) : 12, forKey: "SafaPi.uiFontSize") }
    }

    var interfaceFontFamily: InterfaceFontFamily {
        get { InterfaceFontFamily.from(raw: defaults.string(forKey: "SafaPi.fontFamily")) }
        set { defaults.set(newValue.rawValue, forKey: "SafaPi.fontFamily") }
    }

    /// Selected agent backend. Defaults to `.agy` when unset; unknown values fall back safely.
    var backendKind: AgentBackendKind {
        get {
            guard let raw = defaults.string(forKey: "SafaPi.backendKind") else { return .agy }
            return AgentBackendKind(rawValue: raw) ?? .agy
        }
        set {
            defaults.set(newValue.rawValue, forKey: "SafaPi.backendKind")
        }
    }

    private func modelChoiceKey(for kind: AgentBackendKind) -> String {
        "SafaPi.chatModelChoice.\(kind.rawValue)"
    }

    /// Returns true if a persisted model preference exists for `kind` but is unreadable/invalid.
    func hasCorruptModelChoice(for kind: AgentBackendKind) -> Bool {
        let key = modelChoiceKey(for: kind)
        let effectiveKey: String
        if defaults.object(forKey: key) != nil {
            effectiveKey = key
        } else if kind == .pi && defaults.object(forKey: "SafaPi.chatModelChoice") != nil {
            effectiveKey = "SafaPi.chatModelChoice"
        } else {
            return false
        }
        guard let data = defaults.data(forKey: effectiveKey),
              let choice = try? JSONDecoder().decode(CompanionModelChoice.self, from: data),
              choice.isValid else { return true }
        return false
    }

    /// Per-backend model selection. A malformed saved value fails closed rather than switching provider.
    func modelChoice(for kind: AgentBackendKind) -> CompanionModelChoice? {
        let key = modelChoiceKey(for: kind)
        let effectiveKey: String
        if defaults.object(forKey: key) != nil {
            effectiveKey = key
        } else if kind == .pi && defaults.object(forKey: "SafaPi.chatModelChoice") != nil {
            effectiveKey = "SafaPi.chatModelChoice"
        } else {
            return CompanionModelChoice.defaultChoice(for: kind)
        }
        guard let data = defaults.data(forKey: effectiveKey),
              let choice = try? JSONDecoder().decode(CompanionModelChoice.self, from: data),
              choice.isValid else { return nil }
        return choice
    }

    func setModelChoice(_ choice: CompanionModelChoice?, for kind: AgentBackendKind) {
        let key = modelChoiceKey(for: kind)
        if let choice, choice.isValid, let data = try? JSONEncoder().encode(choice) {
            defaults.set(data, forKey: key)
            if kind == .pi {
                defaults.set(data, forKey: "SafaPi.chatModelChoice")
            }
        } else if choice == nil {
            defaults.removeObject(forKey: key)
            if kind == .pi {
                defaults.removeObject(forKey: "SafaPi.chatModelChoice")
            }
        }
    }

    func runtimeSource(for kind: AgentBackendKind) -> BackendRuntimeSource {
        guard let raw = defaults.string(forKey: "SafaPi.backendRuntimeSource.\(kind.rawValue)"),
              let source = BackendRuntimeSource(rawValue: raw) else {
            return .system
        }
        if source == .managed && kind.preset.managedInstall == nil {
            return .system
        }
        return source
    }

    func setRuntimeSource(_ source: BackendRuntimeSource, for kind: AgentBackendKind) {
        let effective = (source == .managed && kind.preset.managedInstall == nil) ? .system : source
        defaults.set(effective.rawValue, forKey: "SafaPi.backendRuntimeSource.\(kind.rawValue)")
    }

    func customBinaryPath(for kind: AgentBackendKind) -> String? {
        let raw = defaults.string(forKey: "SafaPi.backendCustomPath.\(kind.rawValue)")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw : nil
    }

    func setCustomBinaryPath(_ path: String?, for kind: AgentBackendKind) {
        let key = "SafaPi.backendCustomPath.\(kind.rawValue)"
        let trimmed = path?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(trimmed, forKey: key)
        }
    }

    func configIsolation(for kind: AgentBackendKind) -> BackendConfigIsolation {
        guard let raw = defaults.string(forKey: "SafaPi.backendConfigIsolation.\(kind.rawValue)"),
              let isolation = BackendConfigIsolation(rawValue: raw) else {
            return .sharedReadOnly
        }
        return isolation
    }

    func setConfigIsolation(_ isolation: BackendConfigIsolation, for kind: AgentBackendKind) {
        defaults.set(isolation.rawValue, forKey: "SafaPi.backendConfigIsolation.\(kind.rawValue)")
    }

    /// App-only selection for the active backend. A malformed saved value fails closed rather than switching provider.
    var chatModelChoice: CompanionModelChoice? {
        get { modelChoice(for: backendKind) }
        set { setModelChoice(newValue, for: backendKind) }
    }

    var piEphemeralSession: Bool {
        get { boolValue(forKey: Keys.piEphemeralSession, default: false) }
        set { defaults.set(newValue, forKey: Keys.piEphemeralSession) }
    }

    var togglePanelShortcut: GlobalShortcut {
        get {
            guard let data = defaults.data(forKey: Keys.togglePanelShortcut),
                  let shortcut = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
                  shortcut.isValid else {
                return .defaultToggle
            }
            return shortcut
        }
        set {
            guard newValue.isValid, let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: Keys.togglePanelShortcut)
        }
    }

    var isUserHidden: Bool {
        get { boolValue(forKey: Keys.isUserHidden, default: false) }
        set { defaults.set(newValue, forKey: Keys.isUserHidden) }
    }

    private func boolValue(forKey key: String, default defaultValue: Bool) -> Bool {
        if defaults.object(forKey: key) == nil {
            return defaultValue
        }
        return defaults.bool(forKey: key)
    }
}
