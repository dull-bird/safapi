import AppKit
import SafariPiCore
import SwiftUI

struct CompanionSettingsView: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var tracker: SafariWindowTracker
    @ObservedObject var tabMonitor: SafariTabMonitor
    @ObservedObject var piBackend: PiRpcClient
    var translator: PageTranslationController? = nil

    @State private var showStderrLogs: Bool = false
    @AppStorage("SafaPi.showProcessRecords") private var showProcessRecords = false
    @AppStorage("SafaPi.chatFontSize") private var chatFontSize = ChatTypography.defaultSize
    @AppStorage("SafaPi.uiFontSize") private var uiFontSize: Double = 12
    @AppStorage("SafaPi.fontFamily") private var fontFamilyRaw = InterfaceFontFamily.system.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                piBackendCard
                if let translator {
                    TranslationSettingsGroupBox(translator: translator, backend: piBackend, lang: lang)
                }
                CompanionPrivacySettings(companion: tabMonitor.companion)
                SitePacksSettingsView(sitePacks: tabMonitor.sitePacks)
                displayAndDockingCard
                advancedAndDiagnosticsCard
            }
            .padding(12)
        }
    }

    private var displayAndDockingCard: some View {
        GroupBox(L10n.t("显示与窗口", "Display & Window", lang)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.t("界面语言", "Language", lang))
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $appLanguageRaw) {
                        Text("简体中文").tag(AppLanguage.zhHans.rawValue)
                        Text("English").tag(AppLanguage.en.rawValue)
                        Text(L10n.t("跟随系统", "System Default", lang)).tag(AppLanguage.system.rawValue)
                    }
                    .frame(width: 148)
                    .controlSize(.small)
                }

                HStack {
                    Text(L10n.t("吸附位置", "Dock Edge", lang))
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $controller.dockEdge) {
                        Text(L10n.t("右侧", "Right", lang)).tag(DockEdge.right)
                        Text(L10n.t("左侧", "Left", lang)).tag(DockEdge.left)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                    .controlSize(.small)
                }

                Picker(L10n.t("界面与聊天字体", "Font Family", lang), selection: $fontFamilyRaw) {
                    ForEach(InterfaceFontFamily.allCases) { family in Text(family.displayName(for: lang)).tag(family.rawValue) }
                }
                .safapiFont()

                Stepper(L10n.t("聊天字号 \(Int(ChatTypography.clamp(chatFontSize)))", "Chat Font Size \(Int(ChatTypography.clamp(chatFontSize)))", lang), value: $chatFontSize, in: 11...24)
                    .safapiFont()

                Toggle(L10n.t("切回 Safari 时自动显示", "Auto-show when Safari activates", lang), isOn: $controller.autoAttachWhenSafariActivates)
                    .safapiFont()
                Toggle(L10n.t("置顶图钉（跨 App 保持置顶）", "Pin on Top (Keep above other apps)", lang), isOn: $controller.isPinnedOnTop)
                    .safapiFont()

                ToggleHotkeyRecorderRow(controller: controller, lang: lang)

                DisclosureGroup(L10n.t("更多窗口与分屏选项", "More Window & Split Options", lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Stepper(L10n.t("界面字号 \(Int(min(18, max(10, uiFontSize))))", "UI Font Size \(Int(min(18, max(10, uiFontSize))))", lang), value: $uiFontSize, in: 10...18)
                            .safapiFont()
                        Toggle(L10n.t("随屏幕调整侧栏宽度", "Adaptive sidebar width", lang), isOn: $controller.automaticPanelWidth).safapiFont()
                        Toggle(L10n.t("自动最大化 Safari 并左右分屏", "Auto split-maximize Safari", lang), isOn: $controller.autoSplitMaximize).safapiFont()
                        Toggle(L10n.t("自动缩窄 Safari 避让侧栏", "Auto-resize Safari beside sidebar", lang), isOn: $controller.autoShrinkSafari).safapiFont()
                        Toggle(L10n.t("关闭/解吸时恢复 Safari 原位置", "Restore Safari size on close", lang), isOn: $controller.restoreSafariOnClose).safapiFont()
                        Toggle(L10n.t("锁定当前 Safari 窗口", "Lock to current Safari window", lang), isOn: $tracker.isLockedToCurrentWindow).safapiFont()
                        Text(L10n.t("\(controller.toggleShortcut.displayString) 显示或隐藏侧栏；⌘＋ / ⌘－ / ⌘0 调整字号。前置和分屏需要辅助功能权限。", "\(controller.toggleShortcut.displayString) toggles sidebar; ⌘+ / ⌘- / ⌘0 adjusts font size. Accessibility access is required for window docking.", lang))
                            .safapiFont(.small).foregroundStyle(.secondary)

                        if let win = tracker.trackedWindow {
                            Divider()
                            HStack(spacing: 6) {
                                Text("Safari \(Int(win.appKitFrame.width))×\(Int(win.appKitFrame.height))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(L10n.t("立即重贴边", "Re-dock", lang)) {
                                    controller.snapNow()
                                }
                                .controlSize(.mini)
                                if controller.hasSavedOriginalSafariFrame {
                                    Button(L10n.t("恢复原尺寸", "Restore Size", lang)) {
                                        controller.restoreSavedSafariFrameIfNeeded()
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .safapiFont()
            }
            .padding(.top, 4)
        }
    }

    private var advancedAndDiagnosticsCard: some View {
        GroupBox(L10n.t("高级与诊断", "Advanced & Diagnostics", lang)) {
            VStack(alignment: .leading, spacing: 8) {
                DisclosureGroup(L10n.t("标签页权限与自动感知", "Tab Tracking & Permissions", lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.t("助手操控权限", "Assistant Permission Mode", lang))
                                .safapiFont()
                                .foregroundStyle(.secondary)
                            Picker("", selection: $tabMonitor.permissionMode) {
                                ForEach(AgentPermissionMode.allCases) { mode in
                                    Text(mode.label(for: lang)).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                            Text(tabMonitor.permissionMode.summary(for: lang))
                                .safapiFont(.small)
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        Toggle(L10n.t("自动跟踪当前 Safari 标签切换", "Auto-track active Safari tab", lang), isOn: $tabMonitor.isAutoTrackingEnabled)
                            .safapiFont()
                        Toggle(L10n.t("随问题读取当前页正文与选区", "Include page text & selection on send", lang), isOn: $tabMonitor.autoPageContext).safapiFont()
                        Toggle(L10n.t("允许按要求填写草稿（不提交）", "Allow draft field filling (never auto-submits)", lang), isOn: $tabMonitor.allowDraftFilling).safapiFont()
                        Toggle(L10n.t("允许按需查询 Safari 历史", "Allow on-demand Safari history queries", lang), isOn: $tabMonitor.allowBrowserHistory).safapiFont()
                        Text(L10n.t(
                            "活跃时当前标签约 5 秒检查一次；全标签元数据最多每 60 秒刷新，切换事件触发轻量检查。其他 App 活跃、Safari 隐藏/最小化时停止自动读取。",
                            "Polls active tab metadata every ~5s and workspace tabs up to 60s when Safari is active; pauses when Safari is hidden or minimized.",
                            lang
                        ))
                            .safapiFont(.small)
                            .foregroundStyle(.secondary)
                        if tabMonitor.automaticReadErrorPaused {
                            Text(L10n.t("自动元数据读取因错误暂停，不自动重试。", "Automatic metadata reads paused after an error.", lang)).safapiFont(.small).foregroundStyle(.orange)
                            Button(L10n.t("人工重试读取", "Retry Reads", lang)) { Task { await tabMonitor.refreshNow(force: true) } }.controlSize(.small)
                        }
                        Text(L10n.t(
                            "本次自动读取：当前标签 \(tabMonitor.automaticActiveReads)，全标签 \(tabMonitor.automaticWorkspaceReads)，最近耗时 \(tabMonitor.lastAutomaticReadMs) ms",
                            "Reads this session: active \(tabMonitor.automaticActiveReads), workspace \(tabMonitor.automaticWorkspaceReads), last \(tabMonitor.lastAutomaticReadMs) ms",
                            lang
                        ))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
                .safapiFont()

                DisclosureGroup(L10n.t("可用工具与能力目录", "Available Tools & Capabilities", lang)) {
                    RuntimeCapabilitiesView(backend: piBackend, tabs: tabMonitor, permissions: controller.permissions)
                }
                .safapiFont()

                DisclosureGroup(L10n.t("性能监控、诊断与扩展说明", "Performance, Diagnostics & Architecture", lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(L10n.t("显示工具、思考过程与用量（诊断）", "Show tool calls, thinking & token usage", lang), isOn: $showProcessRecords)
                            .safapiFont()
                        PerformanceSettingsView(monitor: controller.performance, companion: tabMonitor.companion)
                        Divider()
                        Text(L10n.t(
                            "无插件模式：基础功能使用 Safari 原生接口，无需扩展。选中文字可用服务、⌥⇧A 或“加入当前选中文字”加入草稿；临时标签请手动关闭。",
                            "Plugin-Free Architecture: Core reading works via native Safari Apple Events with no browser extension required. Selection uses Services, ⌥⇧A, or Add Current Selection.",
                            lang
                        ))
                            .safapiFont(.small).foregroundStyle(.secondary)
                        if piBackend.activeBackend == .pi {
                            Divider()
                            Toggle(L10n.t("必要时让独立模型分析", "Isolated deep analysis when needed", lang), isOn: $piBackend.deepAnalysisEnabled)
                                .safapiFont()
                            Text(L10n.t("仅在当前 Pi 环境启用独立深度分析扩展时可用；无工具、无完整历史、每轮最多2次。", "Available only when the isolated analysis extension is loaded in Pi; no tools, max 2 calls per turn.", lang))
                                .safapiFont(.small).foregroundStyle(.secondary)
                            if piBackend.decisionStatus?.moduleLoaded == true {
                                DecisionSettingsView(backend: piBackend)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .safapiFont()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    private var piBackendCard: some View {
        GroupBox(L10n.t("AI 后端（AGY / Pi / ACP）", "AI Backend (AGY / Pi / ACP)", lang)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.t("当前后端", "Active Backend", lang))
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { piBackend.activeBackend },
                        set: { next in Task { await piBackend.selectBackend(next) } }
                    )) {
                        ForEach(AgentBackendKind.allCases) { kind in
                            let installed = piBackend.detectedBackends[kind] != nil
                            Text(installed ? kind.displayName : L10n.t("\(kind.displayName)（未安装）", "\(kind.displayName) (Not Installed)", lang)).tag(kind)
                        }
                    }
                    .frame(width: 200)
                    .controlSize(.small)
                    .disabled(!piBackend.maySwitchBackendOrRuntime)
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(L10n.t("状态：\(piBackend.connectionState.label(for: lang))", "Status: \(piBackend.connectionState.label(for: lang))", lang))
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
                    Text("CLI: \((path as NSString).abbreviatingWithTildeInPath)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text(L10n.t("当前所选来源未检测到 \(piBackend.activeBackend.displayName) 可执行文件", "\(piBackend.activeBackend.displayName) executable not found for the selected source", lang))
                        .safapiFont(.small)
                        .foregroundStyle(.orange)
                }

                HStack(spacing: 8) {
                    Button(L10n.t("启动", "Start", lang)) {
                        Task { try? await piBackend.startIfNeeded() }
                    }
                    .controlSize(.small)
                    .disabled(piBackend.connectionState == .ready || piBackend.connectionState == .starting)

                    Button(L10n.t("重启", "Restart", lang)) {
                        Task { await piBackend.restart() }
                    }
                    .controlSize(.small)

                    Button(L10n.t("停止", "Stop", lang)) {
                        piBackend.stop()
                    }
                    .controlSize(.small)
                    .disabled(piBackend.connectionState == .stopped)
                }

                DisclosureGroup(L10n.t("安装来源与配置隔离", "Runtime Source & Config Isolation", lang)) {
                    BackendRuntimeManagerView(piBackend: piBackend, runtimeManager: piBackend.runtimeManager)
                        .padding(.top, 4)
                }
                .safapiFont()

                DisclosureGroup(L10n.t("工作目录与会话选项", "Working Directory & Session Options", lang)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("会话工作目录", "Session Working Directory", lang))
                            .safapiFont()
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Text(piBackend.workingDirectoryPath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button(L10n.t("选择目录…", "Choose…", lang)) {
                                chooseWorkingDirectory()
                            }
                            .controlSize(.mini)
                        }
                        Toggle(L10n.t("打开 SafaPi 时自动连接后端", "Connect backend automatically on launch", lang), isOn: $piBackend.autoStartPi)
                            .safapiFont()
                        Toggle(L10n.t("临时聊天，不保存会话", "Ephemeral session (do not save history)", lang), isOn: $piBackend.ephemeralSession)
                            .safapiFont()
                        Text(L10n.t("每个后端单独记忆模型与思考档位，默认使用 AGY Gemini 4 Neon (High)；不修改终端 CLI 全局设置。", "Remembers model & thinking level per backend independently without modifying terminal CLI defaults.", lang))
                            .safapiFont(.small).foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
                .safapiFont()

                if !piBackend.lastStderrLines.isEmpty {
                    DisclosureGroup(L10n.t("进程诊断日志 (\(piBackend.lastStderrLines.count))", "Process Stderr Logs (\(piBackend.lastStderrLines.count))", lang), isExpanded: $showStderrLogs) {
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
        panel.prompt = L10n.t("选择", "Choose", lang)
        if panel.runModal() == .OK, let url = panel.url {
            piBackend.workingDirectoryPath = url.path
        }
    }
}

@MainActor
private final class HotkeyRecorderCoordinator: ObservableObject {
    @Published private(set) var isRecording = false
    @Published var errorMessage: String?
    private nonisolated(unsafe) var monitor: Any?
    private var onRecordingChanged: ((Bool) -> Void)?

    func toggle(
        lang: ResolvedAppLanguage,
        onCommit: @escaping (GlobalShortcut) -> Bool,
        onRecordingChanged: @escaping (Bool) -> Void
    ) {
        if isRecording {
            stop()
            return
        }
        self.onRecordingChanged = onRecordingChanged
        errorMessage = nil
        isRecording = true
        onRecordingChanged(true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let code = UInt32(event.keyCode)
            if code == 53 {
                self.stop()
                return nil
            }
            if (54...63).contains(code) {
                return nil
            }
            var carbonMods: UInt32 = 0
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.contains(.command) { carbonMods |= GlobalShortcut.cmdModifier }
            if flags.contains(.option) { carbonMods |= GlobalShortcut.optionModifier }
            if flags.contains(.control) { carbonMods |= GlobalShortcut.controlModifier }
            if flags.contains(.shift) { carbonMods |= GlobalShortcut.shiftModifier }

            let candidate = GlobalShortcut(keyCode: code, carbonModifiers: carbonMods)
            guard candidate.isValid else {
                self.errorMessage = L10n.t(
                    "需包含 ⌘ / ⌥ / ⌃ 并避开系统常用键",
                    "Include ⌘ / ⌥ / ⌃ and avoid reserved keys",
                    lang
                )
                return nil
            }
            if onCommit(candidate) {
                self.errorMessage = nil
                self.stop()
            } else {
                self.errorMessage = L10n.t(
                    "该快捷键可能已被占用，请换一组",
                    "Shortcut may be in use; try another",
                    lang
                )
            }
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            onRecordingChanged?(false)
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}

private struct ToggleHotkeyRecorderRow: View {
    @ObservedObject var controller: CompanionPanelController
    let lang: ResolvedAppLanguage
    @StateObject private var recorder = HotkeyRecorderCoordinator()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(L10n.t("显隐快捷键", "Toggle Shortcut", lang))
                    .safapiFont()
                Spacer()
                Button {
                    recorder.toggle(
                        lang: lang,
                        onCommit: { controller.updateToggleShortcut($0) },
                        onRecordingChanged: { controller.setShortcutRecording($0) }
                    )
                } label: {
                    Text(recorder.isRecording
                         ? L10n.t("请按快捷键…", "Press shortcut…", lang)
                         : controller.toggleShortcut.displayString)
                        .safapiFont(.small, weight: .medium)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 78, minHeight: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(recorder.isRecording ? SafaPiTheme.accent.opacity(0.14) : Color.secondary.opacity(0.10))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(recorder.isRecording ? SafaPiTheme.accent : Color.secondary.opacity(0.28), lineWidth: 1)
                        )
                }
                .buttonStyle(SafaPiInteractiveButtonStyle())
                .accessibilityLabel(L10n.t(
                    "录制显示或隐藏侧栏的快捷键，当前为 \(controller.toggleShortcut.displayString)",
                    "Record shortcut to toggle sidebar, currently \(controller.toggleShortcut.displayString)",
                    lang
                ))

                if controller.toggleShortcut != .defaultToggle && !recorder.isRecording {
                    Button(L10n.t("重置", "Reset", lang)) {
                        recorder.errorMessage = nil
                        _ = controller.resetToggleShortcut()
                    }
                    .controlSize(.small)
                }
            }

            if let error = recorder.errorMessage {
                Text(error)
                    .safapiFont(.small)
                    .foregroundStyle(SafaPiTheme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L10n.t(
                "同一组快捷键一键打开或隐藏；隐藏后会保持隐藏，直到再次按下或从菜单栏打开。",
                "One shortcut toggles open and hidden. Once hidden, it stays hidden until you reopen it.",
                lang
            ))
            .safapiFont(.small)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear {
            recorder.stop()
        }
    }
}

private struct TranslationSettingsGroupBox: View {
    @ObservedObject var translator: PageTranslationController
    @ObservedObject var backend: PiRpcClient
    let lang: ResolvedAppLanguage

    var body: some View {
        GroupBox(L10n.t("沉浸式翻译", "Immersive Translation", lang)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.t("目标语言", "Target Language", lang))
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $translator.targetLanguage) {
                        ForEach(PageTranslationTargetLanguage.allCases) { target in
                            Text(target.menuLabel(for: lang)).tag(target)
                        }
                    }
                    .frame(width: 170)
                    .controlSize(.small)
                }

                HStack {
                    Text(L10n.t("翻译模型", "Translation Model", lang))
                        .safapiFont()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button {
                            translator.selectModel("follow")
                        } label: {
                            HStack {
                                Text(L10n.t("跟随当前对话模型", "Follow Chat Model", lang))
                                if translator.selectedModelKey == "follow" { Image(systemName: "checkmark") }
                            }
                        }
                        Button {
                            translator.selectModel("auto")
                        } label: {
                            HStack {
                                Text(L10n.t("自动选择最快/最省", "Auto Fastest / Cheapest", lang))
                                if translator.selectedModelKey == "auto" { Image(systemName: "checkmark") }
                            }
                        }
                        let groups = PiModelProviderGroup.grouped(backend.availableModels, selectedProvider: nil)
                        if !groups.isEmpty {
                            Divider()
                            if groups.count == 1, let single = groups.first {
                                ForEach(single.models) { model in
                                    modelButton(model)
                                }
                            } else {
                                ForEach(groups) { group in
                                    Menu(group.displayName) {
                                        ForEach(group.models) { model in
                                            modelButton(model)
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(translator.currentModelMenuLabel(for: lang))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: 190, alignment: .trailing)
                    .controlSize(.small)
                }

                Text(L10n.t(
                    "直接复用当前 Agent CLI 并发翻译当前视口并随滚动按需补翻；默认跟随你的对话模型，也可单独改选更便宜快速的模型。",
                    "Powered directly by your active Agent CLI with concurrent viewport-first batches and lazy scroll translation; follows your chat model by default or can use a cheaper/faster model independently.",
                    lang
                ))
                .safapiFont(.small)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func modelButton(_ model: PiModelInfo) -> some View {
        let isSelected = translator.selectedModelKey == model.qualifiedKey || translator.selectedModelKey == model.id
        Button {
            translator.selectModel(model.qualifiedKey)
        } label: {
            HStack {
                Text(model.displayName)
                if isSelected { Image(systemName: "checkmark") }
            }
        }
    }
}


