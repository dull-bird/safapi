import Foundation

/// Bounded limits enforced when loading declarative community/built-in Site Packs.
public enum SitePackLimits {
    public static let schemaVersion = 1
    public static let maxFileBytes = 65_536
    public static let maxUserPacks = 64
    public static let maxHosts = 32
    public static let maxHostPrefixes = 16
    public static let maxPathPatterns = 16
    public static let maxPatternLength = 160
    public static let maxQuickActions = 6
    public static let maxExtractFields = 12
    public static let maxExcludeSelectors = 12
    public static let maxSelectorLength = 200
    public static let maxGuidanceLength = 800
}

public enum SitePackSource: String, Equatable, Sendable {
    case builtIn
    case user
}

public struct SitePackLocalizedText: Equatable, Hashable, Sendable {
    public let zh: String
    public let en: String

    public init(zh: String, en: String) {
        self.zh = zh
        self.en = en
    }

    public func text(for language: ResolvedAppLanguage) -> String {
        switch language {
        case .en: return en.isEmpty ? zh : en
        case .zh: return zh.isEmpty ? en : zh
        }
    }

    public static func parse(_ raw: Any?, maxLength: Int) -> SitePackLocalizedText? {
        if let str = raw as? String {
            let trimmed = sanitize(str, maxLength: maxLength)
            guard !trimmed.isEmpty else { return nil }
            return SitePackLocalizedText(zh: trimmed, en: trimmed)
        }
        if let dict = raw as? [String: Any] {
            let zhRaw = (dict["zh"] as? String) ?? (dict["zh-Hans"] as? String) ?? ""
            let enRaw = (dict["en"] as? String) ?? ""
            let zhClean = sanitize(zhRaw, maxLength: maxLength)
            let enClean = sanitize(enRaw, maxLength: maxLength)
            let resolvedZh = zhClean.isEmpty ? enClean : zhClean
            let resolvedEn = enClean.isEmpty ? zhClean : enClean
            guard !resolvedZh.isEmpty else { return nil }
            return SitePackLocalizedText(zh: resolvedZh, en: resolvedEn)
        }
        return nil
    }

    static func sanitize(_ raw: String, maxLength: Int) -> String {
        let strippedScalars = raw.unicodeScalars.filter { scalar in
            if scalar == "\n" || scalar == "\t" { return true }
            return !CharacterSet.controlCharacters.contains(scalar)
        }
        let cleaned = String(String.UnicodeScalarView(strippedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(maxLength))
    }
}

public struct SitePackMatcher: Equatable, Sendable {
    public let hosts: [String]
    public let hostPrefixes: [String]
    public let pathPatterns: [String]
    public let excludePathPatterns: [String]
    public let pageKinds: [String]
    public let requiresVideo: Bool?

    public init(
        hosts: [String] = [],
        hostPrefixes: [String] = [],
        pathPatterns: [String] = [],
        excludePathPatterns: [String] = [],
        pageKinds: [String] = [],
        requiresVideo: Bool? = nil
    ) {
        self.hosts = hosts
        self.hostPrefixes = hostPrefixes
        self.pathPatterns = pathPatterns
        self.excludePathPatterns = excludePathPatterns
        self.pageKinds = pageKinds
        self.requiresVideo = requiresVideo
    }

    public func matches(url rawURL: String, pageKind: String = "web", hasVideo: Bool = false) -> Bool {
        guard let parsed = SafariBrowserPolicy.publicWebURL(rawURL),
              let host = parsed.host?.lowercased(), !host.isEmpty else {
            return false
        }
        if let requiresVideo, requiresVideo != hasVideo {
            return false
        }
        let normalizedKind = pageKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hostMatched = !hosts.isEmpty && hosts.contains { domain in
            host == domain || host.hasSuffix("." + domain)
        }
        let prefixMatched = !hostPrefixes.isEmpty && hostPrefixes.contains { prefix in
            host.hasPrefix(prefix)
        }
        let kindMatched = !pageKinds.isEmpty && pageKinds.contains(normalizedKind)

        let hasHostCriteria = !hosts.isEmpty || !hostPrefixes.isEmpty
        if hasHostCriteria {
            // If pageKinds is also specified (e.g. pdf on generic host), match either host criteria OR explicit pageKind.
            guard hostMatched || prefixMatched || kindMatched else { return false }
        } else if !pageKinds.isEmpty {
            guard kindMatched else { return false }
        } else if pathPatterns.isEmpty {
            return false
        }

        let path = parsed.path
        let searchTarget = path + (parsed.query.map { "?" + $0 } ?? "")
        if !excludePathPatterns.isEmpty {
            for pattern in excludePathPatterns {
                if Self.regexMatches(pattern, in: path) || Self.regexMatches(pattern, in: searchTarget) {
                    return false
                }
            }
        }
        if !pathPatterns.isEmpty && !kindMatched {
            let matchedPath = pathPatterns.contains { pattern in
                Self.regexMatches(pattern, in: path) || Self.regexMatches(pattern, in: searchTarget)
            }
            if !matchedPath { return false }
        }
        return true
    }

    var specificityScore: Int {
        hosts.count * 2 + hostPrefixes.count + pathPatterns.count * 3 + pageKinds.count
    }

    private static func regexMatches(_ pattern: String, in candidate: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        return regex.firstMatch(in: candidate, range: range) != nil
    }
}

public struct SitePackProactiveConfig: Equatable, Sendable {
    public let enabled: Bool?
    public let introGuidance: SitePackLocalizedText?
    public let highlightGuidance: SitePackLocalizedText?
    public let chatGuidance: SitePackLocalizedText?
    public let a2uiGuidance: SitePackLocalizedText?

    public init(
        enabled: Bool? = nil,
        introGuidance: SitePackLocalizedText? = nil,
        highlightGuidance: SitePackLocalizedText? = nil,
        chatGuidance: SitePackLocalizedText? = nil,
        a2uiGuidance: SitePackLocalizedText? = nil
    ) {
        self.enabled = enabled
        self.introGuidance = introGuidance
        self.highlightGuidance = highlightGuidance
        self.chatGuidance = chatGuidance
        self.a2uiGuidance = a2uiGuidance
    }

    public var hasPromptGuidance: Bool {
        introGuidance != nil || highlightGuidance != nil || chatGuidance != nil || a2uiGuidance != nil
    }
}

public struct SitePackExtractConfig: Equatable, Sendable {
    public let rootSelector: String?
    public let excludeSelectors: [String]
    public let fields: [String: String]

    public init(
        rootSelector: String? = nil,
        excludeSelectors: [String] = [],
        fields: [String: String] = [:]
    ) {
        self.rootSelector = rootSelector
        self.excludeSelectors = excludeSelectors
        self.fields = fields
    }

    public var isEmpty: Bool {
        (rootSelector?.isEmpty ?? true) && excludeSelectors.isEmpty && fields.isEmpty
    }

    public func toBridgeDictionary() -> [String: Any] {
        var out: [String: Any] = [:]
        if let rootSelector, !rootSelector.isEmpty {
            out["rootSelector"] = rootSelector
        }
        if !excludeSelectors.isEmpty {
            out["excludeSelectors"] = excludeSelectors
        }
        if !fields.isEmpty {
            out["fields"] = fields
        }
        return out
    }
}

public struct SitePackQuickAction: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: SitePackLocalizedText
    public let prompt: SitePackLocalizedText?
    public let icon: String
    public let requiresClarification: Bool
    public let a2uiSurfaceJSON: String?
    public let a2uiSurfaceJSONEn: String?

    public init(
        id: String,
        label: SitePackLocalizedText,
        prompt: SitePackLocalizedText? = nil,
        icon: String = "sparkles",
        requiresClarification: Bool = false,
        a2uiSurfaceJSON: String? = nil,
        a2uiSurfaceJSONEn: String? = nil
    ) {
        self.id = id
        self.label = label
        self.prompt = prompt
        self.icon = PageIntentSuggestions.allowedIcons.contains(icon) ? icon : "sparkles"
        self.requiresClarification = requiresClarification
        self.a2uiSurfaceJSON = a2uiSurfaceJSON
        self.a2uiSurfaceJSONEn = a2uiSurfaceJSONEn
    }

    public func toChatQuickAction(packID: String, language: ResolvedAppLanguage) -> ChatQuickAction {
        ChatQuickAction(
            id: "pack-\(packID)-\(id)",
            label: label.text(for: language),
            prompt: prompt?.text(for: language) ?? "",
            icon: icon,
            requiresClarification: requiresClarification,
            source: .local,
            a2uiSurfaceJSON: language == .en ? (a2uiSurfaceJSONEn ?? a2uiSurfaceJSON) : a2uiSurfaceJSON,
            sitePackID: packID
        )
    }
}

public struct SitePack: Equatable, Sendable, Identifiable {
    public let schemaVersion: Int
    public let id: String
    public let version: String
    public let name: SitePackLocalizedText
    public let description: SitePackLocalizedText?
    public let author: String?
    public let source: SitePackSource
    public let priority: Int
    public let category: WebsiteCategory?
    public let match: SitePackMatcher
    public let proactive: SitePackProactiveConfig?
    public let extract: SitePackExtractConfig?
    public let quickActions: [SitePackQuickAction]

    public var hostSummary: String {
        var tokens: [String] = []
        tokens.append(contentsOf: match.hosts.prefix(3))
        if tokens.count < 3 {
            tokens.append(contentsOf: match.hostPrefixes.prefix(3 - tokens.count).map { $0 + "*" })
        }
        if tokens.isEmpty && !match.pageKinds.isEmpty {
            tokens.append(contentsOf: match.pageKinds.prefix(2))
        }
        let extra = (match.hosts.count + match.hostPrefixes.count) - tokens.count
        let joined = tokens.joined(separator: ", ")
        return extra > 0 ? "\(joined) +\(extra)" : joined
    }

    public var hasA2UICards: Bool {
        quickActions.contains { $0.a2uiSurfaceJSON != nil } || proactive?.a2uiGuidance != nil
    }

    public func capabilityTags(language: ResolvedAppLanguage) -> [String] {
        var tags: [String] = []
        if !quickActions.isEmpty {
            tags.append(language == .en ? "Quick Actions" : "快捷提问")
        }
        if proactive?.hasPromptGuidance == true {
            tags.append(language == .en ? "Prompts" : "提示词")
        }
        if let extract, !extract.isEmpty {
            tags.append(language == .en ? "Extract" : "结构提取")
        }
        if hasA2UICards {
            tags.append("A2UI")
        }
        if proactive?.enabled == false {
            tags.append(language == .en ? "No Auto-Intro" : "关闭自动导读")
        }
        return tags
    }

    public static func parse(data: Data, fileName: String, source: SitePackSource) throws -> SitePack {
        guard data.count <= SitePackLimits.maxFileBytes else {
            throw SitePackParseError.fileTooLarge(fileName)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SitePackParseError.invalidJSON("Root must be a JSON object")
        }
        guard let schemaVersion = (root["schemaVersion"] as? NSNumber)?.intValue,
              schemaVersion == SitePackLimits.schemaVersion else {
            throw SitePackParseError.unsupportedSchema
        }
        guard let rawID = root["id"] as? String else {
            throw SitePackParseError.invalidID("(missing)")
        }
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard id.range(of: "^[a-z0-9][a-z0-9_-]{1,47}$", options: .regularExpression) != nil else {
            throw SitePackParseError.invalidID(rawID)
        }
        let version = SitePackLocalizedText.sanitize((root["version"] as? String) ?? "1.0.0", maxLength: 32)
        guard let name = SitePackLocalizedText.parse(root["name"], maxLength: 80) else {
            throw SitePackParseError.invalidField("name")
        }
        let description = SitePackLocalizedText.parse(root["description"], maxLength: 240)
        let author = (root["author"] as? String).map { SitePackLocalizedText.sanitize($0, maxLength: 80) }.flatMap { $0.isEmpty ? nil : $0 }
        let priority = (root["priority"] as? NSNumber)?.intValue ?? 50
        let category = (root["category"] as? String).flatMap { WebsiteCategory(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }

        guard let rawMatch = root["match"] as? [String: Any] else {
            throw SitePackParseError.invalidField("match")
        }
        let matcher = try parseMatcher(rawMatch)
        let proactive = parseProactive(root["proactive"] as? [String: Any])
        let extract = try parseExtract(root["extract"] as? [String: Any])
        let quickActions = try parseQuickActions(root["quickActions"] as? [[String: Any]])

        return SitePack(
            schemaVersion: schemaVersion,
            id: id,
            version: version.isEmpty ? "1.0.0" : version,
            name: name,
            description: description,
            author: author,
            source: source,
            priority: min(1000, max(-100, priority)),
            category: category,
            match: matcher,
            proactive: proactive,
            extract: extract,
            quickActions: quickActions
        )
    }

    private static func parseMatcher(_ raw: [String: Any]) throws -> SitePackMatcher {
        let rawHosts = raw["hosts"] as? [String] ?? []
        guard rawHosts.count <= SitePackLimits.maxHosts else {
            throw SitePackParseError.invalidField("match.hosts exceeded \(SitePackLimits.maxHosts)")
        }
        var hosts: [String] = []
        for candidate in rawHosts {
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !clean.isEmpty,
                  clean.count <= 128,
                  !clean.contains("*"),
                  !clean.contains(":"),
                  !clean.contains("/"),
                  clean != "localhost",
                  !clean.hasSuffix(".localhost"),
                  !clean.hasSuffix(".local"),
                  !clean.allSatisfy({ $0.isNumber || $0 == "." }),
                  SafariBrowserPolicy.publicWebURL("https://\(clean)/") != nil else {
                throw SitePackParseError.invalidHost(candidate)
            }
            hosts.append(clean)
        }

        let rawPrefixes = raw["hostPrefixes"] as? [String] ?? []
        guard rawPrefixes.count <= SitePackLimits.maxHostPrefixes else {
            throw SitePackParseError.invalidField("match.hostPrefixes exceeded \(SitePackLimits.maxHostPrefixes)")
        }
        var hostPrefixes: [String] = []
        for candidate in rawPrefixes {
            let clean = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !clean.isEmpty, clean.count <= 48, !clean.contains("*"), !clean.contains("/") else {
                throw SitePackParseError.invalidHost(candidate)
            }
            hostPrefixes.append(clean)
        }

        let pathPatterns = try parseRegexList(raw["pathPatterns"] as? [String] ?? [], field: "match.pathPatterns")
        let excludePathPatterns = try parseRegexList(raw["excludePathPatterns"] as? [String] ?? [], field: "match.excludePathPatterns")
        let pageKinds = (raw["pageKinds"] as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        let requiresVideo = raw["requiresVideo"] as? Bool

        guard !hosts.isEmpty || !hostPrefixes.isEmpty || !pageKinds.isEmpty else {
            throw SitePackParseError.invalidField("match requires at least one of hosts, hostPrefixes, or pageKinds")
        }

        return SitePackMatcher(
            hosts: hosts,
            hostPrefixes: hostPrefixes,
            pathPatterns: pathPatterns,
            excludePathPatterns: excludePathPatterns,
            pageKinds: pageKinds,
            requiresVideo: requiresVideo
        )
    }

    private static func parseRegexList(_ list: [String], field: String) throws -> [String] {
        guard list.count <= SitePackLimits.maxPathPatterns else {
            throw SitePackParseError.invalidField("\(field) exceeded \(SitePackLimits.maxPathPatterns)")
        }
        var out: [String] = []
        for pattern in list {
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= SitePackLimits.maxPatternLength else {
                throw SitePackParseError.invalidField(field)
            }
            do {
                _ = try NSRegularExpression(pattern: trimmed, options: [.caseInsensitive])
            } catch {
                throw SitePackParseError.invalidRegex(trimmed)
            }
            out.append(trimmed)
        }
        return out
    }

    private static func parseProactive(_ raw: [String: Any]?) -> SitePackProactiveConfig? {
        guard let raw else { return nil }
        return SitePackProactiveConfig(
            enabled: raw["enabled"] as? Bool,
            introGuidance: SitePackLocalizedText.parse(raw["introGuidance"], maxLength: SitePackLimits.maxGuidanceLength),
            highlightGuidance: SitePackLocalizedText.parse(raw["highlightGuidance"], maxLength: SitePackLimits.maxGuidanceLength),
            chatGuidance: SitePackLocalizedText.parse(raw["chatGuidance"], maxLength: SitePackLimits.maxGuidanceLength),
            a2uiGuidance: SitePackLocalizedText.parse(raw["a2uiGuidance"], maxLength: SitePackLimits.maxGuidanceLength)
        )
    }

    private static func parseExtract(_ raw: [String: Any]?) throws -> SitePackExtractConfig? {
        guard let raw else { return nil }
        let rootSelector = try (raw["rootSelector"] as? String).map { sel -> String in
            let clean = try validCSSSelector(sel, field: "extract.rootSelector")
            return clean
        }
        let rawExcludes = raw["excludeSelectors"] as? [String] ?? []
        guard rawExcludes.count <= SitePackLimits.maxExcludeSelectors else {
            throw SitePackParseError.invalidField("extract.excludeSelectors exceeded \(SitePackLimits.maxExcludeSelectors)")
        }
        let excludeSelectors = try rawExcludes.map { try validCSSSelector($0, field: "extract.excludeSelectors") }

        let rawFields = raw["fields"] as? [String: String] ?? [:]
        guard rawFields.count <= SitePackLimits.maxExtractFields else {
            throw SitePackParseError.invalidField("extract.fields exceeded \(SitePackLimits.maxExtractFields)")
        }
        var fields: [String: String] = [:]
        for (key, selector) in rawFields {
            guard key.range(of: "^[A-Za-z0-9_-]{1,40}$", options: .regularExpression) != nil else {
                throw SitePackParseError.invalidField("extract.fields.\(key)")
            }
            fields[key] = try validCSSSelector(selector, field: "extract.fields.\(key)")
        }

        let config = SitePackExtractConfig(rootSelector: rootSelector, excludeSelectors: excludeSelectors, fields: fields)
        return config.isEmpty ? nil : config
    }

    private static func validCSSSelector(_ raw: String, field: String) throws -> String {
        let clean = SitePackLocalizedText.sanitize(raw, maxLength: SitePackLimits.maxSelectorLength + 1)
        guard !clean.isEmpty, clean.count <= SitePackLimits.maxSelectorLength else {
            throw SitePackParseError.invalidField(field)
        }
        let lower = clean.lowercased()
        guard !lower.contains("<script"), !lower.contains("javascript:") else {
            throw SitePackParseError.invalidField(field)
        }
        return clean
    }

    private static func parseQuickActions(_ raw: [[String: Any]]?) throws -> [SitePackQuickAction] {
        guard let raw else { return [] }
        guard raw.count <= SitePackLimits.maxQuickActions else {
            throw SitePackParseError.invalidField("quickActions exceeded \(SitePackLimits.maxQuickActions)")
        }
        var out: [SitePackQuickAction] = []
        var seenIDs: Set<String> = []
        for item in raw {
            guard let rawID = item["id"] as? String else {
                throw SitePackParseError.invalidField("quickActions[].id")
            }
            let actionID = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard actionID.range(of: "^[a-z0-9][a-z0-9_-]{0,47}$", options: .regularExpression) != nil,
                  seenIDs.insert(actionID).inserted else {
                throw SitePackParseError.invalidField("quickActions[].id (\(rawID))")
            }
            guard let label = SitePackLocalizedText.parse(item["label"], maxLength: 32) else {
                throw SitePackParseError.invalidField("quickActions[\(actionID)].label")
            }
            let prompt = SitePackLocalizedText.parse(item["prompt"], maxLength: 600)
            let a2uiJSON: String?
            if let rawSurface = item["a2uiSurface"] as? [String: Any] {
                var validator = A2UISurfaceStore()
                _ = try validator.apply(rawPayload: rawSurface, scope: "site-pack-validation")
                let data = try JSONSerialization.data(withJSONObject: rawSurface, options: [.sortedKeys])
                a2uiJSON = String(decoding: data, as: UTF8.self)
            } else {
                a2uiJSON = nil
            }
            let a2uiJSONEn: String?
            if let rawSurfaceEn = item["a2uiSurfaceEn"] as? [String: Any] {
                var validator = A2UISurfaceStore()
                _ = try validator.apply(rawPayload: rawSurfaceEn, scope: "site-pack-validation")
                let data = try JSONSerialization.data(withJSONObject: rawSurfaceEn, options: [.sortedKeys])
                a2uiJSONEn = String(decoding: data, as: UTF8.self)
            } else {
                a2uiJSONEn = nil
            }
            guard prompt != nil || a2uiJSON != nil || a2uiJSONEn != nil else {
                throw SitePackParseError.invalidField("quickActions[\(actionID)] requires prompt or a2uiSurface")
            }
            let icon = (item["icon"] as? String) ?? "sparkles"
            let clarify = (item["requiresClarification"] as? Bool) ?? false
            out.append(SitePackQuickAction(
                id: actionID,
                label: label,
                prompt: prompt,
                icon: icon,
                requiresClarification: clarify,
                a2uiSurfaceJSON: a2uiJSON,
                a2uiSurfaceJSONEn: a2uiJSONEn
            ))
        }
        return out
    }
}

public enum SitePackParseError: Error, LocalizedError, Equatable, Sendable {
    case fileTooLarge(String)
    case invalidJSON(String)
    case unsupportedSchema
    case invalidID(String)
    case invalidHost(String)
    case invalidRegex(String)
    case invalidField(String)

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge(let name): return "SitePack '\(name)' exceeds max \(SitePackLimits.maxFileBytes) bytes."
        case .invalidJSON(let detail): return "Invalid JSON: \(detail)"
        case .unsupportedSchema: return "Unsupported SitePack schemaVersion (expected \(SitePackLimits.schemaVersion))."
        case .invalidID(let id): return "Invalid SitePack id '\(id)'."
        case .invalidHost(let host): return "Disallowed or invalid match host '\(host)'."
        case .invalidRegex(let pattern): return "Invalid regular expression '\(pattern)'."
        case .invalidField(let field): return "Invalid or out-of-bounds field '\(field)'."
        }
    }
}

public struct SitePackLoadError: Identifiable, Equatable, Sendable {
    public var id: String { "\(fileName):\(message)" }
    public let fileName: String
    public let message: String

    public init(fileName: String, message: String) {
        self.fileName = fileName
        self.message = message
    }
}

public struct SitePackRegistry: Equatable, Sendable {
    public let packs: [SitePack]
    public let loadErrors: [SitePackLoadError]
    public var disabledPackIDs: Set<String>

    public init(
        packs: [SitePack] = [],
        loadErrors: [SitePackLoadError] = [],
        disabledPackIDs: Set<String> = []
    ) {
        self.packs = packs
        self.loadErrors = loadErrors
        self.disabledPackIDs = disabledPackIDs
    }

    public func isEnabled(_ id: String) -> Bool {
        !disabledPackIDs.contains(id)
    }

    public func match(
        url: String,
        title: String = "",
        pageKind: String = "web",
        hasVideo: Bool = false
    ) -> SitePack? {
        _ = title
        let candidates = packs.filter { pack in
            isEnabled(pack.id) && pack.match.matches(url: url, pageKind: pageKind, hasVideo: hasVideo)
        }
        return candidates.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.source != rhs.source { return lhs.source == .user }
            if lhs.match.specificityScore != rhs.match.specificityScore {
                return lhs.match.specificityScore > rhs.match.specificityScore
            }
            return lhs.id < rhs.id
        }.first
    }

    public static func load(
        builtInDirectory: URL?,
        userDirectory: URL?,
        disabledPackIDs: Set<String> = []
    ) -> SitePackRegistry {
        var byID: [String: SitePack] = [:]
        var errors: [SitePackLoadError] = []

        if let builtInDirectory {
            let result = loadDirectory(builtInDirectory, source: .builtIn, maxPacks: Int.max)
            for pack in result.packs { byID[pack.id] = pack }
            errors.append(contentsOf: result.errors)
        }
        if let userDirectory {
            let result = loadDirectory(userDirectory, source: .user, maxPacks: SitePackLimits.maxUserPacks)
            for pack in result.packs { byID[pack.id] = pack }
            errors.append(contentsOf: result.errors)
        }

        let sorted = byID.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.source != rhs.source { return lhs.source == .user }
            return lhs.id < rhs.id
        }
        return SitePackRegistry(packs: sorted, loadErrors: errors, disabledPackIDs: disabledPackIDs)
    }

    private static func loadDirectory(_ directory: URL, source: SitePackSource, maxPacks: Int) -> (packs: [SitePack], errors: [SitePackLoadError]) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return ([], []) }
        let canonicalRoot = directory.resolvingSymlinksInPath()
        let rootPathWithSlash = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"

        guard let entries = try? fm.contentsOfDirectory(
            at: canonicalRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return ([], [])
        }

        var candidateFiles: [URL] = []
        for item in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let resolved = item.resolvingSymlinksInPath()
            if values?.isSymbolicLink == true && !resolved.path.hasPrefix(rootPathWithSlash) {
                continue
            }
            if values?.isDirectory == true {
                let manifest = item.appendingPathComponent("manifest.json")
                if fm.fileExists(atPath: manifest.path) {
                    candidateFiles.append(manifest)
                }
            } else if item.pathExtension.lowercased() == "json" {
                candidateFiles.append(item)
            }
        }

        var packs: [SitePack] = []
        var errors: [SitePackLoadError] = []
        for file in candidateFiles {
            if packs.count >= maxPacks {
                errors.append(SitePackLoadError(fileName: file.lastPathComponent, message: "Exceeded max \(maxPacks) packs in directory."))
                break
            }
            let resolved = file.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(rootPathWithSlash) else {
                errors.append(SitePackLoadError(fileName: file.lastPathComponent, message: "Symlink outside SitePacks directory rejected."))
                continue
            }
            let displayName = resolved.lastPathComponent == "manifest.json"
                ? "\(resolved.deletingLastPathComponent().lastPathComponent)/manifest.json"
                : resolved.lastPathComponent
            do {
                let attrs = try resolved.resourceValues(forKeys: [.fileSizeKey])
                if let size = attrs.fileSize, size > SitePackLimits.maxFileBytes {
                    throw SitePackParseError.fileTooLarge(displayName)
                }
                let data = try Data(contentsOf: resolved)
                let pack = try SitePack.parse(data: data, fileName: displayName, source: source)
                packs.append(pack)
            } catch {
                errors.append(SitePackLoadError(fileName: displayName, message: error.localizedDescription))
            }
        }
        return (packs, errors)
    }
}
