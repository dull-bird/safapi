import Foundation

/// Detects newly opened child/derived tabs within the same Safari window after Cmd+Click or target="_blank" navigation.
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
}
