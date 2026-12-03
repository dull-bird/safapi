import Foundation

/// Presentation-only grouping. Provider IDs remain opaque; models never move to
/// another provider just because they share a model name or an upstream vendor.
public struct PiModelProviderGroup: Equatable, Identifiable, Sendable {
    public let provider: String
    public let models: [PiModelInfo]
    public var id: String { provider }
    public var displayName: String {
        switch provider {
        case "antigravity": return "AGY (Antigravity)"
        case "claude-acp": return "Claude Code"
        case "codex-acp": return "Codex"
        case "kimi-acp": return "Kimi CLI"
        case "openai-hkrc": return "HKRC"
        case "openai-decision": return "OpenAI Decision"
        case "openai": return "OpenAI"
        case "anthropic": return "Anthropic"
        case "google": return "Google"
        case "github-copilot": return "GitHub Copilot"
        case "kimi-coding": return "Kimi Coding"
        case "xai": return "xAI"
        default: return provider
        }
    }

    public static func grouped(_ models: [PiModelInfo], selectedProvider: String?) -> [Self] {
        let groups = Dictionary(grouping: models, by: \.provider).map { provider, values in
            var seen = Set<String>()
            let unique = values.filter { seen.insert($0.id).inserted }.sorted {
                let nameOrder = order($0.displayName, $1.displayName)
                return nameOrder == .orderedSame ? $0.id < $1.id : nameOrder == .orderedAscending
            }
            return Self(provider: provider, models: unique)
        }
        return groups.sorted {
            let aSelected = $0.provider == selectedProvider
            let bSelected = $1.provider == selectedProvider
            if aSelected != bSelected { return aSelected }
            let nameOrder = order($0.displayName, $1.displayName)
            return nameOrder == .orderedSame ? $0.provider < $1.provider : nameOrder == .orderedAscending
        }
    }

    private static func order(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive, .numeric], locale: Locale(identifier: "en_US_POSIX"))
    }
}
