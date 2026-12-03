import AppKit
import SafariPiCore
import SwiftUI

struct RuntimeCapabilitiesView: View {
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    @ObservedObject var permissions: PermissionsManager
    var body: some View {
        GroupBox("Safari Companion，实际能力目录") {
            VStack(alignment: .leading, spacing: 8) {
                if let catalog = backend.runtimeCapabilities {
                    Text("运行时已注册 \(catalog.tools.count) 项，模型可见 \(catalog.tools.filter(\.active).count) 项")
                    ForEach(catalog.tools) { tool in
                        DisclosureGroup {
                            Text(tool.description).textSelection(.enabled)
                            Text("宿主状态：\(availability(tool.name))").foregroundStyle(.secondary)
                            DisclosureGroup("参数定义（实际 schema）") {
                                Text(tool.parameters).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                            }
                        } label: {
                            HStack { Text(tool.name).font(.system(size: 10, design: .monospaced)); Spacer(); Text(tool.active ? "模型可见" : "未声明给模型").foregroundStyle(tool.active ? .green : .secondary) }
                        }
                    }
                } else { Text("尚未收到运行时目录；不能把配置文件当作已加载成功。").foregroundStyle(.secondary) }
                if let error = backend.capabilityError { Text(error).foregroundStyle(.orange) }
                Button("刷新真实工具目录（不调用模型）") {
                    permissions.refresh()
                    Task { await backend.refreshCapabilities() }
                }.disabled(backend.connectionState != .ready)
                Text("自动化：\(tabs.automationBlocked ? "被拒绝，需人工重试" : (tabs.registry.tabs.isEmpty ? "未验证" : "最近元数据读取成功"))；辅助功能：\(permissions.isAccessibilityTrusted ? "已授权" : "未授权")。正文脚本与系统历史访问按实际操作验证；未在启动时反复弹窗测试。").foregroundStyle(.secondary)
                Text("无终端、任意文件/JS、跨App控制、自动提交或付款。元数据跟踪、整页预读、长期记忆、模型发送分别控制；工具已注册不等于所有权限都已通过。").foregroundStyle(.secondary)
                Text("扩展方式：新增受审计的 bridge 定义、宿主操作和 profile 白名单后，目录自动读取运行时注册结果。不扫描全局插件；本版不支持任意插件安装/热加载。").foregroundStyle(.secondary)
                Text("Decision + CUA：用于外部 Pi 开发/验收检查点，不加载到此隔离聊天后端，不随页面刷新调用。其调用/跳过/错误以外部实际标注为准，此处不宣称运行状态。").foregroundStyle(.secondary)
            }.font(.caption2).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }
    }
    private func availability(_ name: String) -> String {
        switch name {
        case "safari_close_temp_tabs": return "自动清理不可用；仅返回拒绝，不关闭任何标签，请手动关闭"
        case "safari_fill_field": return tabs.allowDraftFilling ? "草稿填写允许；需同页同文档与原值校验，绝不提交" : "宿主已关闭草稿填写"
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
}
