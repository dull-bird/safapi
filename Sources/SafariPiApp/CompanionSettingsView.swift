import AppKit
import SafariPiCore
import SwiftUI

struct CompanionSettingsView: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var tracker: SafariWindowTracker
    @ObservedObject var tabMonitor: SafariTabMonitor
    @ObservedObject var piBackend: PiRpcClient

    @State private var showStderrLogs: Bool = false
    @AppStorage("SafaPi.showProcessRecords") private var showProcessRecords = false
    @AppStorage("SafaPi.chatFontSize") private var chatFontSize = ChatTypography.defaultSize
    @AppStorage("SafaPi.uiFontSize") private var uiFontSize: Double = 12
    @AppStorage("SafaPi.fontFamily") private var fontFamilyRaw = InterfaceFontFamily.system.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                GroupBox("聊天显示") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("显示工具、思考过程与用量（诊断）", isOn: $showProcessRecords)
                        Picker("界面与聊天字体", selection: $fontFamilyRaw) {
                            ForEach(InterfaceFontFamily.allCases) { family in Text(family.displayName).tag(family.rawValue) }
                        }
                        Stepper("界面字号 \(Int(min(18, max(10, uiFontSize))))", value: $uiFontSize, in: 10...18)
                        Stepper("聊天字号 \(Int(ChatTypography.clamp(chatFontSize)))", value: $chatFontSize, in: 11...24)
                        Text("⌘＋ / ⌘＝ 放大聊天，⌘－ 缩小，⌘0 复原。设置跨重启保留；代码与数学保留专用字体。工具失败仍会提示。")
                            .safapiFont(.small).foregroundStyle(.secondary)
                    }.safapiFont().padding(.top, 4)
                }
                dockingControlCard
                tabAwarenessCard
                GroupBox("无插件模式") {
                    Text("基础功能使用 Safari 原生接口，无需扩展。选中文字可用服务、⌥⇧A 或“加入当前选中文字”加入草稿。无法确认身份的标签可从历史选择对话；临时标签请手动关闭。")
                        .safapiFont(.small).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
                CompanionPrivacySettings(companion: tabMonitor.companion)
                PerformanceSettingsView(monitor: controller.performance, companion: tabMonitor.companion)
                RuntimeCapabilitiesView(backend: piBackend, tabs: tabMonitor, permissions: controller.permissions)
                if piBackend.activeBackend == .pi {
                    GroupBox("独立深度分析") {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("必要时让独立模型分析", isOn: $piBackend.deepAnalysisEnabled)
                            Text("仅在当前 Pi 环境启用独立深度分析扩展时可用；无工具、无完整历史、每轮最多2次、单次75秒/6000输出tokens。模型不可用不替换，关闭立即阻止新请求并取消进行中的分析。")
                                .safapiFont(.small).foregroundStyle(.secondary)
                        }
                    }
                    if piBackend.decisionStatus?.moduleLoaded == true {
                        DecisionSettingsView(backend: piBackend)
                    }
                }
                piBackendCard
            }
            .padding(12)
        }
    }

    private var dockingControlCard: some View {
        GroupBox("窗口分屏与吸附") {
            VStack(alignment: .leading, spacing: 8) {
                Text("一个侧栏跟随当前 Safari 窗口。点击 SafaPi 时带出对应浏览器窗口，聊天输入留在侧栏。前置和跟随需要辅助功能权限；无法确认目标时不改用其他窗口。")
                    .safapiFont(.small).foregroundStyle(.secondary)
                Text("⌥⇧P 显示或隐藏侧栏。").safapiFont(.small).foregroundStyle(.secondary)
                HStack {
                    Text("吸附位置")
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $controller.dockEdge) {
                        Text("右侧").tag(DockEdge.right)
                        Text("左侧").tag(DockEdge.left)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                    .controlSize(.small)
                }

                Toggle("随屏幕调整侧栏宽度", isOn: $controller.automaticPanelWidth).safapiFont()
                Toggle("自动最大化 Safari 并左右分屏", isOn: $controller.autoSplitMaximize)
                    .safapiFont()
                Toggle("自动缩窄 Safari 避让侧栏", isOn: $controller.autoShrinkSafari)
                    .safapiFont()
                Toggle("关闭/解吸时恢复 Safari 原位置", isOn: $controller.restoreSafariOnClose)
                    .safapiFont()
                Toggle("切回 Safari 时自动显示", isOn: $controller.autoAttachWhenSafariActivates)
                    .safapiFont()
                Toggle("置顶图钉（切去其他 App 仍可见）", isOn: $controller.isPinnedOnTop)
                    .safapiFont()
                Toggle("锁定当前 Safari 窗口", isOn: $tracker.isLockedToCurrentWindow)
                    .safapiFont()
                Text("锁定时不随其他窗口切换。读取网页需要锁定窗口仍是 Safari 当前窗口；否则请切回该窗口或解除锁定。")
                    .safapiFont(.small).foregroundStyle(.secondary)

                if let win = tracker.trackedWindow {
                    Divider()
                    HStack {
                        Text("Safari: \(Int(win.appKitFrame.width))×\(Int(win.appKitFrame.height))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        if controller.hasSavedOriginalSafariFrame {
                            Button("恢复原尺寸") {
                                controller.restoreSavedSafariFrameIfNeeded()
                            }
                            .controlSize(.mini)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private var tabAwarenessCard: some View {
        GroupBox("标签页自动感知") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("自动跟踪当前 Safari 标签切换", isOn: $tabMonitor.isAutoTrackingEnabled)
                    .safapiFont()
                Toggle("随问题读取当前页正文与选区", isOn: $tabMonitor.autoPageContext).safapiFont()
                Toggle("允许按要求填写草稿（不提交）", isOn: $tabMonitor.allowDraftFilling).safapiFont()
                Toggle("允许按需查询 Safari 历史", isOn: $tabMonitor.allowBrowserHistory).safapiFont()
                Text("活跃时当前标签约 5 秒检查一次；全标签元数据最多每 60 秒刷新，切换事件触发轻量检查。空闲/低电量降频至 30/120 秒；其他 App 活跃、Safari 隐藏/最小化时停止自动读取。显式发送/工具请求会实时刷新。")
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
                if tabMonitor.automaticReadErrorPaused {
                    Text("自动元数据读取因错误暂停，不自动重试。").safapiFont(.small).foregroundStyle(.orange)
                    Button("人工重试读取") { Task { await tabMonitor.refreshNow(force: true) } }.controlSize(.small)
                }
                Text("本次自动读取：当前标签 \(tabMonitor.automaticActiveReads)，全标签 \(tabMonitor.automaticWorkspaceReads)，最近耗时 \(tabMonitor.lastAutomaticReadMs) ms（非 CPU 占用率）")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private var piBackendCard: some View {
        GroupBox("多后端连接（AGY / Pi / ACP）") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("当前后端")
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { piBackend.activeBackend },
                        set: { next in Task { await piBackend.selectBackend(next) } }
                    )) {
                        ForEach(AgentBackendKind.allCases) { kind in
                            let installed = piBackend.detectedBackends[kind] != nil
                            Text(installed ? kind.displayName : "\(kind.displayName)（未安装）").tag(kind)
                        }
                    }
                    .frame(width: 200)
                    .controlSize(.small)
                    .disabled(!piBackend.mayChangeNativeConfiguration)
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text("状态：\(piBackend.connectionState.label)")
                        .safapiFont(.body, weight: .medium)
                    if let pid = piBackend.childPID {
                        Text("PID \(pid)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if case .error(let msg) = piBackend.connectionState {
                    Text(msg)
                        .safapiFont(.small)
                        .foregroundStyle(.red)
                }

                if let path = piBackend.detectedPiPath {
                    Text("CLI：\(path)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("当前所选来源未检测到 \(piBackend.activeBackend.displayName) 可执行文件")
                        .safapiFont(.small)
                        .foregroundStyle(.orange)
                }

                BackendRuntimeManagerView(piBackend: piBackend, runtimeManager: piBackend.runtimeManager)

                HStack(spacing: 8) {
                    Button("启动") {
                        Task { try? await piBackend.startIfNeeded() }
                    }
                    .controlSize(.small)
                    .disabled(piBackend.connectionState == .ready || piBackend.connectionState == .starting)

                    Button("重启") {
                        Task { await piBackend.restart() }
                    }
                    .controlSize(.small)

                    Button("停止") {
                        piBackend.stop()
                    }
                    .controlSize(.small)
                    .disabled(piBackend.connectionState == .stopped)
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("会话工作目录")
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Text(piBackend.workingDirectoryPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("选择目录…") {
                            chooseWorkingDirectory()
                        }
                        .controlSize(.mini)
                    }
                }

                Text("专用环境：Safari Companion；实际工具见能力目录。AGY 与其他 ACP 后端通过标准 ACP 与 SafaPi 私有 Safari MCP 接入，仅放行 Safari 网页工具并拒绝文件写入与终端命令；Pi 后端保留原有独立配置。会话保存在 SafaPi 私有目录。")
                    .safapiFont(.small).foregroundStyle(.secondary)

                Text("SafaPi 为每个后端单独保存模型与思考档位，默认使用 AGY Gemini 4 Neon (High)；不改终端 CLI 的全局默认设置。").safapiFont(.small).foregroundStyle(.secondary)

                Toggle("打开 SafaPi 时自动连接后端", isOn: $piBackend.autoStartPi)
                    .safapiFont()
                Toggle("临时聊天，不保存会话", isOn: $piBackend.ephemeralSession)
                    .safapiFont()
                Text("切换保存方式会断开当前连接，重新连接后生效。停止进程会结束临时对话；阅读记忆和学习资料分别控制。").safapiFont(.small).foregroundStyle(.secondary)

                if !piBackend.lastStderrLines.isEmpty {
                    DisclosureGroup("进程诊断日志 (\(piBackend.lastStderrLines.count))", isExpanded: $showStderrLogs) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(piBackend.lastStderrLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                    }
                    .safapiFont()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private var statusColor: Color {
        switch piBackend.connectionState {
        case .stopped: return .secondary
        case .starting: return .orange
        case .ready: return .green
        case .error: return .red
        }
    }

    private func chooseWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: piBackend.workingDirectoryPath)
        panel.prompt = "选择"
        if panel.runModal() == .OK, let url = panel.url {
            piBackend.workingDirectoryPath = url.path
        }
    }
}

