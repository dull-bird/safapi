import AppKit
import SafariPiCore
import SwiftUI

struct RuntimeCapabilitiesView: View {
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    @ObservedObject var permissions: PermissionsManager
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let catalog = backend.runtimeCapabilities {
                Text(L10n.t("运行时已注册 \(catalog.tools.count) 项，模型可见 \(catalog.tools.filter(\.active).count) 项", "Registered \(catalog.tools.count) tools, \(catalog.tools.filter(\.active).count) visible to model", lang))
                ForEach(catalog.tools) { tool in
                    DisclosureGroup {
                        Text(tool.description).textSelection(.enabled)
                        Text(L10n.t("宿主状态：\(availability(tool.name))", "Host status: \(availability(tool.name))", lang)).foregroundStyle(.secondary)
                        DisclosureGroup(L10n.t("参数定义（实际 schema）", "Parameters Schema", lang)) {
                            Text(tool.parameters).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        }
                    } label: {
                        HStack { Text(tool.name).font(.system(size: 10, design: .monospaced)); Spacer(); Text(tool.active ? L10n.t("模型可见", "Visible", lang) : L10n.t("未声明给模型", "Disabled", lang)).foregroundStyle(tool.active ? .green : .secondary) }
                    }
                }
            } else { Text(L10n.t("尚未收到运行时目录；不能把配置文件当作已加载成功。", "No runtime catalog received yet; config files alone do not confirm loading.", lang)).foregroundStyle(.secondary) }
            if let error = backend.capabilityError { Text(error).foregroundStyle(.orange) }
            Button(L10n.t("刷新真实工具目录（不调用模型）", "Refresh Tool Catalog (No Model Call)", lang)) {
                permissions.refresh()
                Task { await backend.refreshCapabilities() }
            }.disabled(backend.connectionState != .ready)
            Text(L10n.t(
                "自动化：\(tabs.automationBlocked ? "被拒绝，需人工重试" : (tabs.registry.tabs.isEmpty ? "未验证" : "最近元数据读取成功"))；辅助功能：\(permissions.isAccessibilityTrusted ? "已授权" : "未授权")。正文脚本与系统历史访问按实际操作验证；未在启动时反复弹窗测试。",
                "Automation: \(tabs.automationBlocked ? "Denied, manual retry needed" : (tabs.registry.tabs.isEmpty ? "Unverified" : "Metadata OK")); Accessibility: \(permissions.isAccessibilityTrusted ? "Granted" : "Not Granted").",
                lang
            )).foregroundStyle(.secondary)
            Text(L10n.t("无终端、任意文件/JS、跨App控制、自动提交或付款。元数据跟踪、整页预读、长期记忆、模型发送分别控制；工具已注册不等于所有权限都已通过。", "No shell, arbitrary file/JS access, cross-app control, auto-submit, or payments.", lang)).foregroundStyle(.secondary)
            Text(L10n.t("扩展方式：新增受审计的 bridge 定义、宿主操作和 profile 白名单后，目录自动读取运行时注册结果。不扫描全局插件；本版不支持任意插件安装/热加载。", "Extensions: audited bridge definitions and allowlisted operations only; global/untrusted extensions are never loaded.", lang)).foregroundStyle(.secondary)
            Text(L10n.t("Decision + CUA：用于外部 Pi 开发/验收检查点，不加载到此隔离聊天后端，不随页面刷新调用。其调用/跳过/错误以外部实际标注为准，此处不宣称运行状态。", "Decision + CUA: external dev checkpoints only; not loaded in this isolated Safari session.", lang)).foregroundStyle(.secondary)
        }.font(.caption2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }
    private func availability(_ name: String) -> String {
        if lang == .en { return enAvailability(name) }
        return zhAvailability(name)
    }
    private func zhAvailability(_ name: String) -> String {
        switch name {
        case "safari_close_temp_tabs": return "自动清理不可用；仅返回拒绝，不关闭任何标签，请手动关闭"
        case "safari_a2ui": return "原生 SwiftUI 声明式交互卡片；仅渲染白名单组件，不执行任意 HTML 或脚本"
        case "safari_highlight_page": return tabs.permissionMode.allows(operation: "highlight_page") ? "当前权限（\(tabs.permissionMode.label(for: .zh))）已允许本地只读重点高亮" : "当前权限为「\(tabs.permissionMode.label(for: .zh))」，已禁用网页高亮"
        case "safari_translate_page": return tabs.permissionMode.allows(operation: "translate_page") ? "无插件网页沉浸式翻译；支持双语对照与无损替换模式" : "当前权限为「\(tabs.permissionMode.label(for: .zh))」，已禁用网页翻译"
        case "safari_navigate_tab": return tabs.permissionMode.allows(operation: "navigate_tab") ? "当前页安全跳转、前进/后退与刷新；仅限公开 HTTP(S)" : "当前权限为「\(tabs.permissionMode.label(for: .zh))」，需「浏览操控」"
        case "safari_click_element": return tabs.permissionMode.allows(operation: "click_element") ? "可点击安全菜单、筛选与分页；硬拦截支付、删除、密码及非搜索提交" : "当前权限为「\(tabs.permissionMode.label(for: .zh))」，需「浏览操控」"
        case "safari_scroll_page": return tabs.permissionMode.allows(operation: "scroll_page") ? "已允许滚动当前网页或内部控制台列表容器" : "当前权限为「\(tabs.permissionMode.label(for: .zh))」，已禁用自动滚动"
        case "safari_fill_field":
            if !tabs.permissionMode.allows(operation: "fill_field") { return "当前权限为「\(tabs.permissionMode.label(for: .zh))」，已禁用草稿填写" }
            return tabs.allowDraftFilling ? "草稿填写允许；需同页同文档与原值校验，绝不提交" : "宿主已关闭草稿填写"
        case "safari_history": return tabs.allowBrowserHistory ? "仅按需查询；系统历史文件权限尚需实际验证" : "宿主关闭系统历史；仅会话记录可用"
        case "safari_pin_tab": return permissions.isAccessibilityTrusted ? "辅助功能已授权；仍需原生菜单结果验证" : "缺少辅助功能权限"
        case "web_search", "web_read":
            let env = ProcessInfo.processInfo.environment
            if !(env["EXA_API_KEY"] ?? "").isEmpty || !(env["BRAVE_API_KEY"] ?? "").isEmpty {
                return "已配置直连搜索 API Key；网络权限以实际请求为准"
            }
            if let custom = env["SAFAPI_SEARCH_HELPER"], !custom.isEmpty, FileManager.default.fileExists(atPath: custom) {
                return "自定义 search helper 存在；凭据/网络权限以实际请求为准"
            }
            let helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills/search-tools/scripts/search_tools.py")
            return FileManager.default.fileExists(atPath: helper.path) ? "本地 search helper 存在；凭据/网络权限以实际请求为准" : "未配置 EXA_API_KEY / BRAVE_API_KEY"
        default: return tabs.automationBlocked ? "Safari 自动化被拒绝" : "元数据/正文权限分开验证；正文需 Safari 允许 AppleEvents JavaScript"
        }
    }
    private func enAvailability(_ name: String) -> String {
        switch name {
        case "safari_close_temp_tabs": return "Unavailable; always refuses to close tabs automatically"
        case "safari_a2ui": return "Native SwiftUI declarative UI cards; allowlisted components only, no arbitrary HTML/JS"
        case "safari_highlight_page": return tabs.permissionMode.allows(operation: "highlight_page") ? "Enabled in \(tabs.permissionMode.label(for: .en)) mode (read-only overlay)" : "Disabled in \(tabs.permissionMode.label(for: .en)) mode"
        case "safari_translate_page": return tabs.permissionMode.allows(operation: "translate_page") ? "Plugin-free Immersive Translate in bilingual or lossless replace mode" : "Disabled in \(tabs.permissionMode.label(for: .en)) mode"
        case "safari_navigate_tab": return tabs.permissionMode.allows(operation: "navigate_tab") ? "Safe in-tab navigation, back/forward, and reload for public HTTP(S)" : "Requires Browser Control mode"
        case "safari_click_element": return tabs.permissionMode.allows(operation: "click_element") ? "Safe clicking on menus/filters/tabs; blocks pay, delete, password, and submit" : "Requires Browser Control mode"
        case "safari_scroll_page": return tabs.permissionMode.allows(operation: "scroll_page") ? "Scrolling webpage and scrollable console panes allowed" : "Disabled in \(tabs.permissionMode.label(for: .en)) mode"
        case "safari_fill_field":
            if !tabs.permissionMode.allows(operation: "fill_field") { return "Disabled in \(tabs.permissionMode.label(for: .en)) mode" }
            return tabs.allowDraftFilling ? "Draft-only filling enabled; never submits forms" : "Disabled in Settings"
        case "safari_history": return tabs.allowBrowserHistory ? "On-demand only; requires macOS history access" : "System history disabled in Settings"
        case "safari_pin_tab": return permissions.isAccessibilityTrusted ? "Accessibility granted; verified via Safari menu" : "Accessibility permission required"
        case "web_search", "web_read":
            let env = ProcessInfo.processInfo.environment
            if !(env["EXA_API_KEY"] ?? "").isEmpty || !(env["BRAVE_API_KEY"] ?? "").isEmpty { return "API key configured in environment" }
            if let custom = env["SAFAPI_SEARCH_HELPER"], !custom.isEmpty, FileManager.default.fileExists(atPath: custom) { return "Custom SAFAPI_SEARCH_HELPER configured" }
            let helper = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills/search-tools/scripts/search_tools.py")
            return FileManager.default.fileExists(atPath: helper.path) ? "Local search helper detected" : "EXA_API_KEY / BRAVE_API_KEY not set"
        default: return tabs.automationBlocked ? "Safari Automation denied" : "Requires Safari Allow JavaScript from Apple Events for page body"
        }
    }
}
