import CryptoKit
import Foundation

public enum SafariTabGroupParser {
    /// Extracts the active Safari native Tab Group name from Safari's Accessibility
    /// toolbar picker description. Returns nil when Safari is on default ungrouped tabs.
    public static func parsePickerDescription(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let ungrouped: Set<String> = [
            "标签页组选择器",
            "標籤頁群組選擇器",
            "分頁群組選擇器",
            "Tab Group picker"
        ]
        if ungrouped.contains(trimmed) { return nil }

        let patterns: [(prefix: String, suffix: String)] = [
            ("标签页组选择器，目前已选择", "标签页组"),
            ("Tab Group picker, ", " Tab Group is currently selected"),
            ("標籤頁群組選擇器，目前已選取", "標籤頁群組"),
            ("分頁群組選擇器，現已選擇", "分頁群組")
        ]
        for (prefix, suffix) in patterns {
            guard trimmed.hasPrefix(prefix), trimmed.hasSuffix(suffix),
                  trimmed.count > prefix.count + suffix.count else { continue }
            let start = trimmed.index(trimmed.startIndex, offsetBy: prefix.count)
            let end = trimmed.index(trimmed.endIndex, offsetBy: -suffix.count)
            var extracted = String(trimmed[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if extracted.hasPrefix("「"), extracted.hasSuffix("」"), extracted.count >= 2 {
                extracted = String(extracted.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !extracted.isEmpty, extracted.count <= 120 { return extracted }
        }
        return nil
    }

    /// Generates a stable RFC-4122-formatted UUID for a native Safari Tab Group name
    /// so its conversation scope persists cleanly across tab switches and app restarts.
    public static func deterministicScopeID(forGroupName name: String) -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var bytes = Array(SHA256.hash(data: Data(("safapi-safari-tab-group/1\n" + normalized).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let p1 = hex.prefix(8)
        let p2 = hex.dropFirst(8).prefix(4)
        let p3 = hex.dropFirst(12).prefix(4)
        let p4 = hex.dropFirst(16).prefix(4)
        let p5 = hex.dropFirst(20).prefix(12)
        return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
    }
}

public struct ConversationTopic: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    /// Optional explicit window-wide binding. Automatic single-window link groups keep this nil.
    public var windowID: Int?
    public init(id: String = UUID().uuidString, name: String, windowID: Int? = nil) {
        self.id = id; self.name = String(name.prefix(80)); self.windowID = windowID
    }
}

/// Manages conversation scoping across Safari native Tab Groups (when detected via AX toolbar)
/// and automatic same-window link lineages without spawning extra Safari windows.
public struct TopicConversations: Sendable {
    private struct PendingLinkedTab: Sendable {
        let windowID: Int
        let tabIndex: Int
        let scopeID: String
        let initialURL: String
        let expiresAt: Date
    }

    public private(set) var topics: [ConversationTopic] = []
    private var pages: [String: String] = [:]
    private var pendingLinkedTabs: [PendingLinkedTab] = []
    private var lastDuplicateTarget: String?
    private var duplicateScope = UUID().uuidString
    public init() {}

    @discardableResult public mutating func create(id: String = UUID().uuidString, name: String, windowID: Int? = nil) -> ConversationTopic {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = ConversationTopic(id: id, name: clean.isEmpty ? "研究主题" : clean, windowID: windowID)
        if let i = topics.firstIndex(where: { $0.id == id }) {
            topics[i].name = item.name
            if let windowID { topics[i].windowID = windowID }
            return topics[i]
        }
        topics.append(item); return item
    }

    public mutating func rename(id: String, name: String) {
        guard let i = topics.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        topics[i].name = String(name.prefix(80))
    }

    public mutating func bind(id: String, windowID: Int) {
        guard let i = topics.firstIndex(where: { $0.id == id }) else { return }
        for n in topics.indices where topics[n].windowID == windowID { topics[n].windowID = nil }
        topics[i].windowID = windowID
    }

    /// Links a newly opened tab in the same Safari window to the initiating conversation scope
    /// automatically, without requiring manual topic creation or hijacking unrelated tabs.
    public mutating func linkOpenedTab(
        sourceTab: TrackedTabInfo?,
        sourceScope: String,
        openedWindowID: Int,
        openedTabIndex: Int,
        openedURL: String,
        name: String? = nil,
        now: Date = Date()
    ) {
        let validScope = UUID(uuidString: sourceScope) != nil ? sourceScope : UUID().uuidString
        if let sourceTab {
            pages["\(sourceTab.windowId)\n\(sourceTab.url)"] = validScope
        }
        if !openedURL.isEmpty {
            pages["\(openedWindowID)\n\(openedURL)"] = validScope
        }
        let fallbackName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let topicName = (fallbackName?.isEmpty == false ? fallbackName! : nil)
            ?? sourceTab.flatMap { $0.title.isEmpty ? nil : String($0.title.prefix(40)) }
            ?? "当前探索"
        if !topics.contains(where: { $0.id == validScope }) {
            topics.append(ConversationTopic(id: validScope, name: topicName, windowID: nil))
        } else if let explicit = fallbackName, !explicit.isEmpty {
            rename(id: validScope, name: explicit)
        }
        pendingLinkedTabs.removeAll { $0.expiresAt <= now }
        pendingLinkedTabs.append(PendingLinkedTab(
            windowID: openedWindowID,
            tabIndex: openedTabIndex,
            scopeID: validScope,
            initialURL: openedURL,
            expiresAt: now.addingTimeInterval(20)
        ))
        if pendingLinkedTabs.count > 16 { pendingLinkedTabs.removeFirst(pendingLinkedTabs.count - 16) }
    }

    public func topic(for tab: TrackedTabInfo) -> ConversationTopic? {
        topics.first { $0.windowID == tab.windowId } ?? topics.first { $0.id == pages["\(tab.windowId)\n\(tab.url)"] }
    }

    /// Resolves an active same-window linked tab lineage (created via `linkOpenedTab` or explicit topic binding),
    /// returning `nil` for ordinary unlinked pages so persistent web identity can take over.
    public mutating func resolveLinkedScope(for tab: TrackedTabInfo, now: Date = Date()) -> String? {
        pendingLinkedTabs.removeAll { $0.expiresAt <= now }
        if let pendingIndex = pendingLinkedTabs.firstIndex(where: {
            $0.windowID == tab.windowId && ($0.initialURL == tab.url || ($0.tabIndex == tab.tabIndex && !tab.url.isEmpty && tab.url != "about:blank"))
        }) {
            let pending = pendingLinkedTabs[pendingIndex]
            pages["\(tab.windowId)\n\(tab.url)"] = pending.scopeID
            if !tab.url.isEmpty && tab.url != "about:blank" && tab.url != pending.initialURL {
                pendingLinkedTabs.remove(at: pendingIndex)
            }
            lastDuplicateTarget = nil
            return pending.scopeID
        }
        if let topic = topic(for: tab) {
            lastDuplicateTarget = nil
            return topic.id
        }
        return nil
    }

    /// Updates a specific tab's in-memory scope binding (used when starting a fresh conversation or switching history).
    public mutating func bindPage(tab: TrackedTabInfo, scopeID: String) {
        let key = "\(tab.windowId)\n\(tab.url)"
        pages[key] = scopeID
        pendingLinkedTabs.removeAll { $0.windowID == tab.windowId && ($0.tabIndex == tab.tabIndex || $0.initialURL == tab.url) }
        for idx in topics.indices where topics[idx].windowID == tab.windowId {
            topics[idx].windowID = nil
        }
    }

    /// Removes a specific tab from its current linked topic lineage without disturbing other members.
    public mutating func unlinkPage(tab: TrackedTabInfo) {
        let key = "\(tab.windowId)\n\(tab.url)"
        pages.removeValue(forKey: key)
        pendingLinkedTabs.removeAll { $0.windowID == tab.windowId && ($0.tabIndex == tab.tabIndex || $0.initialURL == tab.url) }
    }

    /// Counts live tabs belonging to the specified topic scope in the provided snapshot.
    public func linkedMemberCount(of topicID: String, in tabs: [TrackedTabInfo]) -> Int {
        members(of: topicID, in: tabs).count
    }

    /// Removes all in-memory references to a deleted conversation scope.
    public mutating func forgetScope(_ scopeID: String) {
        topics.removeAll { $0.id == scopeID }
        pages = pages.filter { $0.value != scopeID }
        pendingLinkedTabs.removeAll { $0.scopeID == scopeID }
    }

    public mutating func scope(
        for tab: TrackedTabInfo?,
        allTabs: [TrackedTabInfo],
        nativeTabGroup: String? = nil,
        now: Date = Date()
    ) -> String {
        guard let tab else { return "standalone" }
        if let group = nativeTabGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !group.isEmpty {
            lastDuplicateTarget = nil
            return SafariTabGroupParser.deterministicScopeID(forGroupName: group)
        }
        pendingLinkedTabs.removeAll { $0.expiresAt <= now }
        if let pendingIndex = pendingLinkedTabs.firstIndex(where: {
            $0.windowID == tab.windowId && ($0.initialURL == tab.url || ($0.tabIndex == tab.tabIndex && !tab.url.isEmpty && tab.url != "about:blank"))
        }) {
            let pending = pendingLinkedTabs[pendingIndex]
            pages["\(tab.windowId)\n\(tab.url)"] = pending.scopeID
            // Keep pending alive while still on initialURL so an immediate redirect also binds;
            // consume once a different final URL lands on that tab index.
            if !tab.url.isEmpty && tab.url != "about:blank" && tab.url != pending.initialURL {
                pendingLinkedTabs.remove(at: pendingIndex)
            }
            lastDuplicateTarget = nil
            return pending.scopeID
        }
        if let topic = topic(for: tab) { lastDuplicateTarget = nil; return topic.id }
        let sameURL = allTabs.filter { $0.windowId == tab.windowId && $0.url == tab.url }
        if sameURL.count > 1 {
            pages.removeValue(forKey: "\(tab.windowId)\n\(tab.url)")
            let key = tab.id + "\n" + tab.url
            if key != lastDuplicateTarget { duplicateScope = UUID().uuidString; lastDuplicateTarget = key }
            return duplicateScope
        }
        lastDuplicateTarget = nil
        let key = "\(tab.windowId)\n\(tab.url)"
        if let scope = pages[key] { return scope }
        let scope = UUID().uuidString; pages[key] = scope
        return scope
    }

    public func members(of topicID: String, in tabs: [TrackedTabInfo]) -> [TrackedTabInfo] {
        let window = topics.first(where: { $0.id == topicID })?.windowID
        return tabs.filter { (window != nil && $0.windowId == window) || pages["\($0.windowId)\n\($0.url)"] == topicID }
    }
}
