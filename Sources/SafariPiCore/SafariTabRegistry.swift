import Foundation

public struct TrackedTabInfo: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let windowId: Int
    public let tabIndex: Int
    public let title: String
    public let url: String
    public let host: String
    public let isActive: Bool
    public let lastActiveAt: Date?
    public let sharedKeys: [String]

    public init(
        id: String,
        windowId: Int,
        tabIndex: Int,
        title: String,
        url: String,
        host: String,
        isActive: Bool,
        lastActiveAt: Date? = nil,
        sharedKeys: [String] = []
    ) {
        self.id = id
        self.windowId = windowId
        self.tabIndex = tabIndex
        self.title = title
        self.url = url
        self.host = host
        self.isActive = isActive
        self.lastActiveAt = lastActiveAt
        self.sharedKeys = sharedKeys
    }

    public var asMetadata: SafariTabMetadata {
        SafariTabMetadata(
            id: id,
            windowId: windowId,
            tabIndex: tabIndex,
            title: title,
            url: url,
            isActive: isActive
        )
    }
}

/// Maintains live open-tab awareness, MRU switch order, and lightweight cross-tab relationship keys
/// (arXiv ID, GitHub repo, normalized domain) without keeping full page bodies in memory.
public struct SafariTabRegistry: Equatable, Sendable {
    public private(set) var tabs: [TrackedTabInfo] = []
    public private(set) var activeTabId: String? = nil
    public private(set) var recentTabIds: [String] = []
    public private(set) var lastUpdatedAt: Date? = nil

    private static let ignoredSearchHosts: Set<String> = [
        "google.com", "bing.com", "baidu.com", "duckduckgo.com", "search.yahoo.com"
    ]

    public init() {}

    @discardableResult
    public mutating func update(from snapshot: SafariWorkspaceSnapshot, now: Date = Date()) -> Bool {
        let oldSignature = tabs.map { ($0.id, $0.title, $0.url, $0.isActive) }
        let oldActive = activeTabId

        var previousDates: [String: Date] = [:]
        for tab in tabs {
            if let dt = tab.lastActiveAt {
                previousDates[tab.id] = dt
            }
        }

        let frontActiveId = snapshot.frontActiveTab?.id
        var nextTabs: [TrackedTabInfo] = []
        for window in snapshot.windows {
            for tab in window.tabs {
                let isFrontActive = (tab.id == frontActiveId) || (frontActiveId == nil && tab.isActive)
                let activeAt = isFrontActive ? now : previousDates[tab.id]
                let host = Self.normalizedHost(from: tab.url)
                let keys = Self.extractSharedKeys(title: tab.title, url: tab.url, host: host)
                nextTabs.append(
                    TrackedTabInfo(
                        id: tab.id,
                        windowId: tab.windowId,
                        tabIndex: tab.tabIndex,
                        title: tab.title,
                        url: tab.url,
                        host: host,
                        isActive: tab.isActive,
                        lastActiveAt: activeAt,
                        sharedKeys: keys
                    )
                )
            }
        }

        let validIds = Set(nextTabs.map(\.id))
        recentTabIds.removeAll { !validIds.contains($0) }

        if let frontActiveId, validIds.contains(frontActiveId) {
            recentTabIds.removeAll { $0 == frontActiveId }
            recentTabIds.insert(frontActiveId, at: 0)
            if recentTabIds.count > 30 {
                recentTabIds = Array(recentTabIds.prefix(30))
            }
            activeTabId = frontActiveId
        } else {
            activeTabId = nextTabs.first(where: { $0.isActive })?.id ?? nextTabs.first?.id
        }

        tabs = nextTabs
        lastUpdatedAt = now

        let newSignature = nextTabs.map { ($0.id, $0.title, $0.url, $0.isActive) }
        if oldActive != activeTabId || oldSignature.count != newSignature.count {
            return true
        }
        return zip(oldSignature, newSignature).contains { lhs, rhs in
            lhs != rhs
        }
    }

    /// Patch only the current tab between full workspace refreshes. Other tabs are not claimed fresh.
    @discardableResult
    public mutating func updateActiveTab(_ tab: SafariTabMetadata, now: Date = Date()) -> Bool {
        let previous = activeTab
        var metadata = tabs.filter { $0.id != tab.id }.map { old in
            SafariTabMetadata(id: old.id, windowId: old.windowId, tabIndex: old.tabIndex, title: old.title, url: old.url,
                              isActive: old.windowId == tab.windowId ? false : old.isActive)
        }
        metadata.append(tab)
        let windowIds = [tab.windowId] + Set(metadata.map(\.windowId)).filter { $0 != tab.windowId }.sorted()
        let windows = windowIds.map { wid in
            SafariWindowMetadata(id: wid, name: "Safari", tabs: metadata.filter { $0.windowId == wid }.sorted { $0.tabIndex < $1.tabIndex })
        }
        // Reuse MRU/relationship construction; retain the workspace timestamp as its staleness indicator.
        let workspaceDate = lastUpdatedAt
        _ = update(from: SafariWorkspaceSnapshot(source: .appleEventsMetadataOnly, windows: windows), now: now)
        lastUpdatedAt = workspaceDate
        return previous?.id != tab.id || previous?.url != tab.url || previous?.title != tab.title
    }

    public mutating func clear() {
        tabs.removeAll()
        activeTabId = nil
        recentTabIds.removeAll()
        lastUpdatedAt = nil
    }

    public var activeTab: TrackedTabInfo? {
        if let activeTabId, let match = tabs.first(where: { $0.id == activeTabId }) {
            return match
        }
        return tabs.first(where: { $0.isActive }) ?? tabs.first
    }

    public var previousTab: TrackedTabInfo? {
        guard let currentId = activeTab?.id else { return nil }
        for id in recentTabIds where id != currentId {
            if let match = tabs.first(where: { $0.id == id }) {
                return match
            }
        }
        return nil
    }

    public func tab(id: String) -> TrackedTabInfo? {
        tabs.first(where: { $0.id == id })
    }

    public func relatedTabs(for tabId: String, limit: Int = 5) -> [(tab: TrackedTabInfo, reason: String)] {
        guard let target = tab(id: tabId), !target.sharedKeys.isEmpty else {
            return []
        }

        let targetKeys = Set(target.sharedKeys)
        var scored: [(tab: TrackedTabInfo, score: Int, reason: String)] = []

        for candidate in tabs where candidate.id != tabId {
            let shared = candidate.sharedKeys.filter { targetKeys.contains($0) }
            guard !shared.isEmpty else { continue }

            var bestScore = 0
            var bestReason = ""
            for key in shared {
                let (score, label): (Int, String)
                if key.hasPrefix("arxiv:") {
                    score = 100
                    label = String(key.dropFirst("arxiv:".count))
                } else if key.hasPrefix("github:") {
                    score = 90
                    label = String(key.dropFirst("github:".count))
                } else if key.hasPrefix("host:") {
                    score = 30
                    label = String(key.dropFirst("host:".count))
                } else {
                    score = 10
                    label = key
                }
                if score > bestScore {
                    bestScore = score
                    bestReason = label
                }
            }

            if bestScore > 0 {
                scored.append((candidate, bestScore, bestReason))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let lRecent = recentTabIds.firstIndex(of: lhs.tab.id) ?? Int.max
            let rRecent = recentTabIds.firstIndex(of: rhs.tab.id) ?? Int.max
            return lRecent < rRecent
        }

        return scored.prefix(max(0, limit)).map { ($0.tab, $0.reason) }
    }

    public func findTabs(query: String, limit: Int = 10) -> [TrackedTabInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return orderedTabsByPriority().prefix(max(1, limit)).map { $0 }
        }

        let tokens = trimmed.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        var matches: [(tab: TrackedTabInfo, score: Int)] = []
        for tab in tabs {
            let titleLower = tab.title.lowercased()
            let urlLower = tab.url.lowercased()
            let hostLower = tab.host.lowercased()
            let keysLower = tab.sharedKeys.joined(separator: " ").lowercased()
            let idLower = tab.id.lowercased()

            var totalScore = 0
            var allMatched = true
            for token in tokens {
                var tokenScore = 0
                if idLower == token {
                    tokenScore += 120
                }
                if titleLower.contains(token) {
                    tokenScore += 40
                }
                if hostLower.contains(token) {
                    tokenScore += 30
                }
                if keysLower.contains(token) {
                    tokenScore += 35
                }
                if urlLower.contains(token) {
                    tokenScore += 20
                }
                if tokenScore == 0 {
                    allMatched = false
                    break
                }
                totalScore += tokenScore
            }

            if allMatched {
                if tab.id == activeTab?.id { totalScore += 15 }
                if let recency = recentTabIds.firstIndex(of: tab.id) {
                    totalScore += max(0, 10 - recency)
                }
                matches.append((tab, totalScore))
            }
        }

        matches.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.tab.windowId == rhs.tab.windowId
                ? lhs.tab.tabIndex < rhs.tab.tabIndex
                : lhs.tab.windowId < rhs.tab.windowId
        }
        return matches.prefix(max(1, limit)).map(\.tab)
    }

    /// Generates a compact ~150–300 token live awareness header with active/previous/related tabs
    /// and a bounded open-tab index (never includes full page bodies).
    public func buildCompactAwarenessHeader(maxTabs: Int = 18, maxTitleChars: Int = 56) -> String? {
        guard !tabs.isEmpty else { return nil }

        var lines: [String] = ["<safari_awareness>"]
        if let active = activeTab {
            lines.append("active_tab: [\(active.id)] \(Self.truncate(active.title, maxChars: maxTitleChars)) | \(active.url)")
            if let prev = previousTab {
                let prevLoc = prev.host.isEmpty ? prev.url : prev.host
                lines.append("previous_tab: [\(prev.id)] \(Self.truncate(prev.title, maxChars: maxTitleChars)) | \(prevLoc)")
            }
            let related = relatedTabs(for: active.id, limit: 4)
            if !related.isEmpty {
                let relStr = related.map { item in
                    "[\(item.tab.id)] (\(item.reason)) \(Self.truncate(item.tab.title, maxChars: 42))"
                }.joined(separator: "; ")
                lines.append("related_tabs: \(relStr)")
            }
        }

        let ordered = orderedTabsByPriority()
        let listed = ordered.prefix(max(1, maxTabs))
        lines.append("<open_tabs count=\"\(tabs.count)\">")
        for tab in listed {
            let activeFlag = tab.id == activeTab?.id ? " [active]" : ""
            let hostPart = tab.host.isEmpty ? "" : " (\(tab.host))"
            lines.append("- [\(tab.id)]\(activeFlag) \(Self.truncate(tab.title, maxChars: maxTitleChars))\(hostPart)")
        }
        if tabs.count > listed.count {
            lines.append("... +\(tabs.count - listed.count) more tabs (use safari_find_tabs to search)")
        }
        lines.append("</open_tabs>")
        lines.append("</safari_awareness>")
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private func orderedTabsByPriority() -> [TrackedTabInfo] {
        var result: [TrackedTabInfo] = []
        var seen = Set<String>()

        func appendIfNew(_ tab: TrackedTabInfo?) {
            guard let tab, !seen.contains(tab.id) else { return }
            seen.insert(tab.id)
            result.append(tab)
        }

        appendIfNew(activeTab)
        appendIfNew(previousTab)
        if let activeId = activeTab?.id {
            for rel in relatedTabs(for: activeId, limit: 4) {
                appendIfNew(rel.tab)
            }
        }
        for recentId in recentTabIds {
            appendIfNew(tab(id: recentId))
        }
        for tab in tabs {
            appendIfNew(tab)
        }
        return result
    }

    static func normalizedHost(from urlString: String) -> String {
        guard let host = URL(string: urlString)?.host?.lowercased(), !host.isEmpty else {
            return ""
        }
        if host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }

    static func extractSharedKeys(title: String, url: String, host: String) -> [String] {
        var keys: [String] = []
        var seen = Set<String>()

        func add(_ key: String) {
            if !seen.contains(key) {
                seen.insert(key)
                keys.append(key)
            }
        }

        // Match arXiv paper IDs across arxiv.org, alphaxiv.org, huggingface.co/papers, GitHub, etc.
        let combined = "\(url) \(title)"
        if let regex = try? NSRegularExpression(pattern: #"\b(\d{4}\.\d{4,5})\b"#) {
            let range = NSRange(combined.startIndex..<combined.endIndex, in: combined)
            for match in regex.matches(in: combined, range: range) {
                if let r = Range(match.range(at: 1), in: combined) {
                    add("arxiv:\(combined[r])")
                }
            }
        }

        // Match GitHub owner/repo path.
        if host == "github.com", let parsed = URL(string: url) {
            let parts = parsed.pathComponents.filter { $0 != "/" && !$0.isEmpty }
            if parts.count >= 2 {
                let owner = parts[0].lowercased()
                let repo = parts[1].lowercased().replacingOccurrences(of: ".git", with: "")
                if !owner.isEmpty && !repo.isEmpty {
                    add("github:\(owner)/\(repo)")
                }
            }
        }

        if !host.isEmpty && !ignoredSearchHosts.contains(host) {
            add("host:\(host)")
        }

        return keys
    }

    private static func truncate(_ text: String, maxChars: Int) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxChars, maxChars > 1 else { return cleaned }
        return "\(cleaned.prefix(maxChars - 1))…"
    }
}
