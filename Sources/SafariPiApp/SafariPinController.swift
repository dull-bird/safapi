import AppKit
import ApplicationServices
import SafariPiCore

/// Safari exposes pinned tabs in its UI, not its AppleEvents tab dictionary.
/// Never guesses shortcuts or coordinates: require an enabled, identified menu item.
@MainActor
enum SafariPinController {
    static func setPinned(_ desired: Bool, title: String) throws -> Bool {
        guard AXIsProcessTrusted() else { throw SafariContextError.executionFailed("固定标签需要 SafaPi 辅助功能权限") }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first else { throw SafariContextError.safariNotRunning }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        // The documented Safari route is Control-click tab → Pin Tab.
        // Search browser chrome only, never descend into webpage AXWebArea.
        if let selected = selectedTab(element, title: title),
           AXUIElementPerformAction(selected, kAXShowMenuAction as CFString) == .success {
            defer { cancel(element) }
            let wanted = desired ? ["Pin Tab", "固定标签页", "固定标签"] : ["Unpin Tab", "取消固定标签页", "取消固定标签"]
            let opposite = desired ? ["Unpin Tab", "取消固定标签页", "取消固定标签"] : ["Pin Tab", "固定标签页", "固定标签"]
            if let existing = findChrome(element, titles: opposite), enabled(existing) { return desired }
            if let item = findChrome(element, titles: wanted), enabled(item) {
                guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success,
                      let after = selectedTab(element, title: title),
                      AXUIElementPerformAction(after, kAXShowMenuAction as CFString) == .success,
                      let verification = findChrome(element, titles: opposite), enabled(verification) else {
                    throw failure("固定操作已请求但无法验证上下文菜单状态，请人工检查")
                }
                return desired
            }
            cancel(element)
        }
        guard let rawBar = attribute(element, kAXMenuBarAttribute), CFGetTypeID(rawBar) == AXUIElementGetTypeID() else { throw failure("无法读取 Safari 菜单栏") }
        let bar = rawBar as! AXUIElement
        let windows = children(bar).first { ["Window", "窗口"].contains(string($0, kAXTitleAttribute)) }
        guard let windows, AXUIElementPerformAction(windows, kAXPressAction as CFString) == .success else { throw failure("找不到 Safari 窗口菜单") }
        defer { cancel(windows) }
        let pinTitles = ["Pin Tab", "固定标签页", "固定标签"]
        let unpinTitles = ["Unpin Tab", "取消固定标签页", "取消固定标签"]
        let desiredTitles = desired ? pinTitles : unpinTitles
        let oppositeTitles = desired ? unpinTitles : pinTitles
        if find(windows, titles: oppositeTitles) != nil { return desired }
        guard let action = find(windows, titles: desiredTitles), enabled(action) else { throw failure("未找到可用的固定/取消固定标签菜单项（系统语言或页面状态不支持）") }
        guard AXUIElementPerformAction(action, kAXPressAction as CFString) == .success else { throw failure("Safari 未接受固定操作") }
        guard AXUIElementPerformAction(windows, kAXPressAction as CFString) == .success,
              let verified = find(windows, titles: oppositeTitles), enabled(verified) else { throw failure("固定操作已请求，但菜单状态未能验证；请检查 Safari") }
        return desired
    }

    private static func chromeElements(_ root: AXUIElement) -> [AXUIElement] {
        var queue = [root]; var result: [AXUIElement] = []; var index = 0
        while index < queue.count && index < 1500 {
            let el = queue[index]; index += 1
            if string(el, kAXRoleAttribute) == "AXWebArea" { continue }
            result.append(el); queue.append(contentsOf: children(el).prefix(150))
        }
        return result
    }
    private static func selectedTab(_ app: AXUIElement, title: String) -> AXUIElement? {
        guard !title.isEmpty else { return nil }
        let candidates = chromeElements(app).filter { el in
            let role = string(el, kAXRoleAttribute)
            guard ["AXRadioButton", "AXTab"].contains(role) else { return false }
            let selected = (attribute(el, kAXSelectedAttribute) as? Bool == true) || (attribute(el, kAXValueAttribute) as? Int == 1)
            let label = string(el, kAXTitleAttribute) + " " + string(el, kAXDescriptionAttribute)
            return selected && label.contains(title)
        }
        return candidates.count == 1 ? candidates.first : nil
    }
    private static func findChrome(_ root: AXUIElement, titles: [String]) -> AXUIElement? {
        chromeElements(root).first { titles.contains(string($0, kAXTitleAttribute)) }
    }

    private static func failure(_ text: String) -> SafariContextError { .executionFailed(text) }
    private static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value
    }
    private static func children(_ el: AXUIElement) -> [AXUIElement] { attribute(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func string(_ el: AXUIElement, _ name: String) -> String { attribute(el, name) as? String ?? "" }
    private static func enabled(_ el: AXUIElement) -> Bool { attribute(el, kAXEnabledAttribute) as? Bool ?? false }
    private static func find(_ el: AXUIElement, titles: [String], depth: Int = 0) -> AXUIElement? {
        if titles.contains(string(el, kAXTitleAttribute)) { return el }
        guard depth < 4 else { return nil }
        for child in children(el).prefix(150) { if let found = find(child, titles: titles, depth: depth + 1) { return found } }
        return nil
    }
    private static func cancel(_ el: AXUIElement) {
        for child in chromeElements(el) where string(child, kAXRoleAttribute) == "AXMenu" {
            _ = AXUIElementPerformAction(child, kAXCancelAction as CFString)
        }
    }
}
