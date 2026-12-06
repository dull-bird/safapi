import Foundation

public struct SafariTabMetadata: Identifiable, Equatable, Codable, Sendable {
    /// Composite identifier (`windowId:tabIndex` for AppleEvents, or stable `ext:<tabId>` for future extension adapter).
    public let id: String
    public let windowId: Int
    public let tabIndex: Int
    public let title: String
    public let url: String
    public let isActive: Bool

    public init(
        id: String,
        windowId: Int,
        tabIndex: Int,
        title: String,
        url: String,
        isActive: Bool
    ) {
        self.id = id
        self.windowId = windowId
        self.tabIndex = tabIndex
        self.title = title
        self.url = url
        self.isActive = isActive
    }
}

public struct SafariWindowMetadata: Identifiable, Equatable, Codable, Sendable {
    public let id: Int
    public let name: String
    public let tabs: [SafariTabMetadata]

    public init(id: Int, name: String, tabs: [SafariTabMetadata]) {
        self.id = id
        self.name = name
        self.tabs = tabs
    }

    public var activeTab: SafariTabMetadata? {
        tabs.first(where: { $0.isActive })
    }
}

public enum SafariContextSource: String, Codable, Equatable, Sendable {
    case appleEventsMetadataOnly = "apple_events_metadata"
    case safariWebExtension = "safari_web_extension"
}

public struct SafariWorkspaceSnapshot: Equatable, Codable, Sendable {
    public let capturedAt: Date
    public let source: SafariContextSource
    public let windows: [SafariWindowMetadata]

    public init(
        capturedAt: Date = Date(),
        source: SafariContextSource,
        windows: [SafariWindowMetadata]
    ) {
        self.capturedAt = capturedAt
        self.source = source
        self.windows = windows
    }

    public var totalTabCount: Int {
        windows.reduce(0) { $0 + $1.tabs.count }
    }

    public var frontActiveTab: SafariTabMetadata? {
        windows.first?.activeTab
    }
}

public enum SafariContextError: Error, LocalizedError, Equatable, Sendable {
    case safariNotRunning
    case pageTransition
    case automationDenied
    case javascriptFromAppleEventsDisabled
    case parseFailed(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .safariNotRunning:
            return "Safari 当前未运行。"
        case .pageTransition:
            return "标签页正在导航或加载，等待页面稳定。"
        case .automationDenied:
            return "尚未授权 SafaPi 控制 Safari（系统设置 → 隐私与安全性 → 自动化）。"
        case .javascriptFromAppleEventsDisabled:
            return "Safari 尚未允许 AppleEvents 执行页面脚本。请在 Safari 顶部菜单开启：设置 → 高级 → 显示网页开发者功能，然后在「开发」菜单勾选「允许来自 Apple 事件的 JavaScript」；或改用「+ 当前页链接」（无需开启该项）。"
        case .parseFailed(let detail):
            return "解析 Safari 标签快照失败：\(detail)"
        case .executionFailed(let detail):
            return "读取 Safari 标签失败：\(detail)"
        }
    }

    public func localizedMessage(for language: ResolvedAppLanguage) -> String {
        guard language == .en else { return errorDescription ?? "" }
        switch self {
        case .safariNotRunning:
            return "Safari is not running."
        case .pageTransition:
            return "Tab is navigating or loading; waiting for it to settle."
        case .automationDenied:
            return "Automation permission for Safari is not granted (System Settings -> Privacy & Security -> Automation)."
        case .javascriptFromAppleEventsDisabled:
            return "Allow JavaScript from Apple Events is off in Safari (Settings -> Advanced -> Show features for web developers -> Develop menu). Or use Attach Page Link instead."
        case .parseFailed(let detail):
            return "Failed to parse Safari snapshot: \(detail)"
        case .executionFailed(let detail):
            return "Failed to read Safari tab: \(detail)"
        }
    }
}

/// Pluggable Safari context seam.
/// Stage 0 implements this via on-demand AppleEvents metadata;
/// Phase 2 can swap in or layer a Safari Web Extension adapter without changing the UI or Pi backend.
public protocol SafariContextProvider: Sendable {
    var source: SafariContextSource { get }
    func fetchWorkspaceSnapshot() async throws -> SafariWorkspaceSnapshot
}

public enum SafariSnapshotParser {
    private struct RawSnapshot: Decodable {
        let windows: [RawWindow]
    }

    private struct RawWindow: Decodable {
        let id: Int
        let name: String
        let activeTabIndex: Int?
        let tabs: [RawTab]
    }

    private struct RawTab: Decodable {
        let index: Int
        let title: String
        let url: String
    }

    public static func parseJSON(
        _ data: Data,
        source: SafariContextSource = .appleEventsMetadataOnly,
        capturedAt: Date = Date()
    ) throws -> SafariWorkspaceSnapshot {
        let raw: RawSnapshot
        do {
            raw = try JSONDecoder().decode(RawSnapshot.self, from: data)
        } catch {
            throw SafariContextError.parseFailed(error.localizedDescription)
        }

        let windows = raw.windows.map { w in
            let tabs = w.tabs.map { t in
                SafariTabMetadata(
                    id: "\(w.id):\(t.index)",
                    windowId: w.id,
                    tabIndex: t.index,
                    title: t.title.isEmpty ? "(无标题)" : t.title,
                    url: t.url,
                    isActive: w.activeTabIndex == t.index
                )
            }
            return SafariWindowMetadata(id: w.id, name: w.name, tabs: tabs)
        }

        return SafariWorkspaceSnapshot(capturedAt: capturedAt, source: source, windows: windows)
    }
}
