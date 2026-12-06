import Foundation

/// User-controlled autonomy tier governing which Safari operations SafaPi allows per session.
/// Every tier still enforces fail-closed restrictions against passwords, OTPs, payments, deletions, and submits.
public enum AgentPermissionMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case askOnly = "ask_only"
    case browserControl = "browser_control"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .askOnly: return "bubble.left"
        case .browserControl: return "cursorarrow.click.2"
        }
    }

    public static func from(raw: String?) -> AgentPermissionMode {
        guard let raw else { return .browserControl }
        if raw == AgentPermissionMode.askOnly.rawValue {
            return .askOnly
        }
        // Migrate legacy "assist" or unrecognized values cleanly to default Browser Control.
        return .browserControl
    }

    public func label(for language: ResolvedAppLanguage) -> String {
        switch (self, language) {
        case (.askOnly, .zh): return "只读问答"
        case (.askOnly, .en): return "Ask Only"
        case (.browserControl, .zh): return "浏览操控"
        case (.browserControl, .en): return "Browser Control"
        }
    }

    public func summary(for language: ResolvedAppLanguage) -> String {
        switch (self, language) {
        case (.askOnly, .zh):
            return "只读网页、表格与问答（允许互动选项卡）；禁止高亮、翻译、滚动、填草稿及点击跳转"
        case (.askOnly, .en):
            return "Read pages, tables & Q&A only (interactive choice cards allowed); blocks highlights, translation, scrolling, drafting, clicks, and navigation"
        case (.browserControl, .zh):
            return "允许网页标重点、翻译、滚动、草稿填写与安全点击/跳转控制台；仍由宿主硬拦截付款、删除、密码及提交"
        case (.browserControl, .en):
            return "Allows highlights, translation, scrolling, draft filling, and safe clicking/navigation; still hard-blocks payments, deletions, passwords, and submits"
        }
    }

    private static let readOnlyOperations: Set<String> = [
        "ping",
        "current_tab",
        "list_tabs",
        "find_tabs",
        "read_tab",
        "inspect_tab",
        "locate",
        "a2ui",
        "history",
        "topic",
        "web_search",
        "web_read",
        "deep_analysis",
        "close_temp_tabs",
        "translate_batch_context",
        "workspace_list",
        "workspace_read",
        "workspace_search"
    ]

    private static let browserControlOperations: Set<String> = [
        "highlight_page",
        "translate_page",
        "video_danmaku",
        "seek_video",
        "open_url",
        "focus_tab",
        "pin_tab",
        "fill_field",
        "scroll_page",
        "navigate_tab",
        "click_element",
        "workspace_write",
        "workspace_edit",
        "workspace_delete",
        "workspace_run_command",
        "workspace_confirm_acp_tool"
    ]

    private static let toolToBridgeOperation: [String: String] = [
        "safari_current_tab": "current_tab",
        "safari_list_tabs": "list_tabs",
        "safari_find_tabs": "find_tabs",
        "safari_read_tab": "read_tab",
        "safari_inspect_tab": "inspect_tab",
        "safari_locate": "locate",
        "safari_a2ui": "a2ui",
        "safari_history": "history",
        "safari_topic": "topic",
        "safari_close_temp_tabs": "close_temp_tabs",
        "safari_highlight_page": "highlight_page",
        "safari_translate_page": "translate_page",
        "safari_video_danmaku": "video_danmaku",
        "safari_seek_video": "seek_video",
        "safari_open_url": "open_url",
        "safari_focus_tab": "focus_tab",
        "safari_pin_tab": "pin_tab",
        "safari_fill_field": "fill_field",
        "safari_scroll_page": "scroll_page",
        "safari_navigate_tab": "navigate_tab",
        "safari_click_element": "click_element",
        "workspace_list": "workspace_list",
        "workspace_read": "workspace_read",
        "workspace_search": "workspace_search",
        "workspace_write": "workspace_write",
        "workspace_edit": "workspace_edit",
        "workspace_delete": "workspace_delete",
        "workspace_run_command": "workspace_run_command"
    ]

    private static func normalizedOperation(_ raw: String) -> String {
        toolToBridgeOperation[raw] ?? raw
    }

    /// Fail-closed check: unknown operations always return false.
    public func allows(operation: String) -> Bool {
        let op = Self.normalizedOperation(operation)
        if Self.readOnlyOperations.contains(op) {
            return true
        }
        if Self.browserControlOperations.contains(op) {
            return self == .browserControl
        }
        return false
    }

    public static func requiredMode(for operation: String) -> AgentPermissionMode {
        let op = normalizedOperation(operation)
        if readOnlyOperations.contains(op) {
            return .askOnly
        }
        return .browserControl
    }

    public func denialMessage(for operation: String, language: ResolvedAppLanguage) -> String {
        let needed = Self.requiredMode(for: operation)
        if language == .en {
            return "Blocked by current permission mode (\(label(for: .en))): '\(operation)' requires '\(needed.label(for: .en))'. Switch the permission pill below the input box to allow it."
        }
        return "当前权限模式为「\(label(for: .zh))」，已拦截 \(operation)（需要「\(needed.label(for: .zh))」）。请点击输入框左下角权限按钮切换后重试。"
    }

    public func promptAwarenessLine(language: ResolvedAppLanguage) -> String {
        switch (self, language) {
        case (.askOnly, .zh):
            return "[SafaPi Permission Mode: ask_only] 当前用户选择了「只读问答」：只能阅读当前页、查历史与搜索并回答（遇到多个选项时可主动用 safari_a2ui 让用户点选）；不得调用高亮、翻译、填表、滚动、点击或跳转。若用户明确需要操作网页，请先简述准备执行的操作，提示用户把左下角权限切到「浏览操控」。"
        case (.askOnly, .en):
            return "[SafaPi Permission Mode: ask_only] Ask Only mode: read pages/tables and answer questions only (interactive choice cards via safari_a2ui are allowed). Do not highlight, translate, fill fields, scroll, click, or navigate; if requested, briefly describe the intended action and ask the user to switch the composer permission pill to Browser Control."
        case (.browserControl, .zh):
            return "[SafaPi Permission Mode: browser_control] 当前用户已授权「浏览操控」：允许标重点（safari_highlight_page）、沉浸翻译、新开参考页、填写非敏感草稿，以及使用 safari_navigate_tab、safari_click_element、safari_scroll_page 在云控制台、费用中心或分层网页中跳转网址、点击安全菜单/筛选/分页、滚动并多次 safari_inspect_tab 核对表格与正文；支付、下单、删除/释放实例、密码及非搜索提交仍由宿主硬拦截。"
        case (.browserControl, .en):
            return "[SafaPi Permission Mode: browser_control] Browser Control is active: you may highlight (safari_highlight_page), translate, open reference tabs, draft non-sensitive forms, and use safari_navigate_tab, safari_click_element, and safari_scroll_page to navigate, click safe console menus/filters/tabs, scroll, and re-inspect tables iteratively. Payments, deletions, passwords, and non-search form submissions remain hard-blocked by the host."
        }
    }
}
