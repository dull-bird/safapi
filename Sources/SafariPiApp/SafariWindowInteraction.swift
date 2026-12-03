import Foundation

/// Live window references only. This policy does not infer physical tab, profile or
/// persistent window identity from URLs, titles, positions or window-list indices.
@MainActor
enum SafariWindowInteraction {
    static func select<Window: Equatable>(
        locked: Window?, focused: Window?, main: Window?, previous: Window?,
        windows: [Window], isValid: (Window) -> Bool, isMinimized: (Window) -> Bool
    ) -> Window? {
        // A present but temporarily unreadable lock is not permission to follow B.
        if let locked {
            guard windows.contains(locked) else { return nil }
            return isValid(locked) ? locked : nil
        }
        let candidates = [focused, main, previous].compactMap { $0 }
        let live = candidates.filter { windows.contains($0) && isValid($0) }
        if let visible = live.first(where: { !isMinimized($0) }) { return visible }
        // Keep a known minimized target for explicit user restore; never invent a
        // target from enumeration order when focus/main/previous are unavailable.
        if let previous, live.contains(previous) { return previous }
        return live.first
    }

    /// Exactly one captured target and one raise attempt. Revalidate after preparation
    /// because unhide/deminiaturize can race a close. Never retry another window.
    static func raise<Window: Equatable>(
        _ target: Window?, hasPermission: () -> Bool, windows: () -> [Window],
        isValid: (Window) -> Bool, prepare: (Window) -> Bool, perform: (Window) -> Bool
    ) -> Bool {
        guard hasPermission(), let target,
              windows().contains(target), isValid(target), prepare(target),
              windows().contains(target), isValid(target) else { return false }
        return perform(target)
    }
}
