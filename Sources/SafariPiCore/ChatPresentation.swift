import Foundation

public enum InterfaceFontFamily: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case serif
    case rounded
    case mono

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "系统默认（苹方 / SF）"
        case .serif: return "衬线阅读（宋体 / New York）"
        case .rounded: return "圆润无衬线（Rounded）"
        case .mono: return "等宽字体（SF Mono）"
        }
    }

    public var cssFontFamily: String {
        switch self {
        case .system: return "-apple-system, BlinkMacSystemFont, 'PingFang SC', 'Hiragino Sans GB', sans-serif"
        case .serif: return "'Songti SC', 'STSong', ui-serif, 'New York', Georgia, serif"
        case .rounded: return "ui-rounded, 'PingFang SC', -apple-system, sans-serif"
        case .mono: return "ui-monospace, 'SF Mono', Menlo, monospace"
        }
    }

    public static func from(raw: String?) -> InterfaceFontFamily {
        raw.flatMap(InterfaceFontFamily.init(rawValue:)) ?? .system
    }
}

public enum ChatTypography {
    public static let defaultSize: Double = 14
    public static func clamp(_ size: Double) -> Double { size.isFinite ? min(24, max(11, size)) : defaultSize }
    public static func uiFontSize(for chatSize: Double) -> Double { min(18, max(10, clamp(chatSize) - 2)) }
    public static func uiSmallFontSize(for chatSize: Double) -> Double { min(16, max(9, clamp(chatSize) - 3)) }
}

extension ChatEntry {
    public var toolFailures: [ChatAssistantBlock] {
        blocks.filter { if case .toolCall(_, _, _, _, _, true, _) = $0.kind { return true }; return false }
    }

    /// When diagnostics are off, intermediate thinking/tool-only steps are shown via the steady
    /// activity status bar instead of flashing and retracting empty chat bubbles.
    public func isVisible(showDiagnostics: Bool) -> Bool {
        guard role == .assistant else { return true }
        let hasText = !text.isEmpty || blocks.contains { block in
            if case .text(let value, _) = block.kind { return value.contains { !$0.isWhitespace } }
            return false
        }
        return showDiagnostics || hasText || errorMessage != nil || !toolFailures.isEmpty
    }
}

extension PiChatTranscript {
    public func liveActivityLabel(isPreparingPrompt: Bool) -> String? {
        if isPreparingPrompt && !isStreaming { return "正在整理页面信息…" }
        guard isStreaming else { return nil }
        if let active = entries.last(where: { $0.role == .assistant && $0.isStreaming }) {
            for block in active.blocks.reversed() {
                switch block.kind {
                case .toolCall(_, let name, _, _, true, _, _):
                    return Self.runningToolActivityLabel(name)
                case .text(let value, _) where !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                    return "正在回复…"
                case .thinking(_, true):
                    return "正在思考…"
                default:
                    continue
                }
            }
            if !active.plainText.isEmpty { return "正在回复…" }
        }
        if let note = activeStatusNote, !note.isEmpty { return note }
        return "正在思考…"
    }

    private static func runningToolActivityLabel(_ name: String) -> String {
        switch name {
        case "safari_current_tab": return "正在查看当前标签…"
        case "safari_list_tabs": return "正在列出标签页…"
        case "safari_find_tabs": return "正在查找相关标签…"
        case "safari_read_tab": return "正在读取网页正文…"
        case "safari_inspect_tab": return "正在检查页面内容…"
        case "safari_focus_tab": return "正在切换标签页…"
        case "safari_open_url": return "正在打开网页…"
        case "safari_close_temp_tabs": return "正在清理临时标签…"
        case "safari_fill_field": return "正在填写草稿字段…"
        case "safari_locate": return "正在定位原文段落…"
        case "safari_highlight_page": return "正在标注页面重点…"
        case "safari_seek_video": return "正在定位视频时间…"
        case "safari_video_danmaku": return "正在发送本地弹幕…"
        case "safari_history": return "正在查询浏览历史…"
        case "safari_pin_tab": return "正在调整固定标签…"
        case "safari_topic": return "正在整理会话分组…"
        case "web_search": return "正在检索公开资料…"
        case "web_read": return "正在提取公开网页…"
        case "deep_analysis": return "正在进行独立深度分析…"
        default: return "正在处理步骤…"
        }
    }
}
