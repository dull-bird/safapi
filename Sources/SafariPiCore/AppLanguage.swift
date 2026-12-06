import Foundation

public enum ResolvedAppLanguage: String, Equatable, Sendable {
    case zh
    case en
}

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"
    case system = "system"

    public var id: String { rawValue }

    public static let defaultsKey = "SafaPi.appLanguage"

    public static func from(raw: String?) -> AppLanguage {
        guard let raw, let parsed = AppLanguage(rawValue: raw) else { return .zhHans }
        return parsed
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedAppLanguage {
        switch self {
        case .zhHans:
            return .zh
        case .en:
            return .en
        case .system:
            let first = preferredLanguages.first?.lowercased() ?? ""
            return first.hasPrefix("zh") ? .zh : .en
        }
    }
}
