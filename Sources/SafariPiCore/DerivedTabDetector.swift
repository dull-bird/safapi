import Foundation

public enum TabContextContinuationKind: String, Equatable, Sendable {
    case derivedNewTab
    case sameTabNavigation
}

/// Detects newly opened child/derived tabs or same-tab link navigation within the same Safari window
/// so active conversations stay coherent across related pages without hijacking unrelated tabs.
public enum DerivedTabDetector {
    private static let ignoredURLPrefixes = [
        "about:",
        "favorites://",
        "topsites://",
        "bookmarks://",
        "history://"
    ]

    public static func isTrackableTabURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        for prefix in ignoredURLPrefixes where trimmed.hasPrefix(prefix) {
            return false
        }
        return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
    }

    public static func detectNewDerivedTabs(
        previousTabs: [TrackedTabInfo],
        previousActiveTab: TrackedTabInfo?,
        currentTabs: [TrackedTabInfo],
        currentActiveTab: TrackedTabInfo?,
        maxBatchDelta: Int = 3
    ) -> [TrackedTabInfo] {
        guard let sourceTab = previousActiveTab, maxBatchDelta >= 1 else { return [] }
        let prevWindow = previousTabs.filter { $0.windowId == sourceTab.windowId }
        let currWindow = currentTabs.filter { $0.windowId == sourceTab.windowId }
        let delta = currWindow.count - prevWindow.count
        guard delta >= 1, delta <= maxBatchDelta else { return [] }

        var remainingCounts: [String: Int] = [:]
        for tab in prevWindow {
            remainingCounts[tab.url, default: 0] += 1
        }

        var unseen: [TrackedTabInfo] = []
        for tab in currWindow {
            if let count = remainingCounts[tab.url], count > 0 {
                remainingCounts[tab.url] = count - 1
            } else if isTrackableTabURL(tab.url) {
                unseen.append(tab)
            }
        }
        guard !unseen.isEmpty else { return [] }

        let adjacentRange = (sourceTab.tabIndex + 1)...(sourceTab.tabIndex + delta)
        let prioritized = unseen.filter { tab in
            adjacentRange.contains(tab.tabIndex) || tab.id == currentActiveTab?.id
        }
        return prioritized.isEmpty ? unseen : prioritized
    }

    /// Detects in-place link navigation inside the exact same Safari tab (windowId and tabIndex unchanged,
    /// same tab count in that window, and destination URL was not already open in another tab — preventing
    /// false matches when closing a tab shifts an adjacent existing tab into the same tabIndex).
    public static func detectSameTabNavigation(
        previousTabs: [TrackedTabInfo],
        previousActiveTab: TrackedTabInfo?,
        currentTabs: [TrackedTabInfo],
        currentActiveTab: TrackedTabInfo?
    ) -> TrackedTabInfo? {
        guard let prev = previousActiveTab,
              let curr = currentActiveTab,
              prev.windowId == curr.windowId,
              prev.tabIndex == curr.tabIndex,
              prev.url != curr.url,
              !CompanionPrivacy.sameDocumentURL(prev.url, curr.url),
              isTrackableTabURL(curr.url) else {
            return nil
        }

        let prevWindow = previousTabs.filter { $0.windowId == prev.windowId }
        let currWindow = currentTabs.filter { $0.windowId == prev.windowId }
        guard !prevWindow.isEmpty, currWindow.count == prevWindow.count else {
            return nil
        }
        if prevWindow.contains(where: { CompanionPrivacy.sameDocumentURL($0.url, curr.url) }) {
            return nil
        }
        return curr
    }
}
