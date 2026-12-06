import AppKit
import SafariPiCore
import SwiftUI

struct TopicConversationBar: View {
    @ObservedObject var workspace: TopicWorkspace
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    var translator: PageTranslationController? = nil
    var onNewConversation: () -> Void = {}
    @State private var showingHistory = false
    @State private var workspaceError: String?
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    private var barIcon: String {
        if workspace.isViewingHistoricalOverride { return "clock.arrow.circlepath" }
        if workspace.activeNativeTabGroup != nil { return "rectangle.stack" }
        return "bubble.left.and.text.bubble.right"
    }

    private var displayTitle: String {
        if let group = workspace.activeNativeTabGroup, !workspace.isViewingHistoricalOverride {
            return L10n.t("标签页组：", "Tab Group: ", lang) + group
        }
        if workspace.isViewingHistoricalOverride, workspace.title == "历史对话" {
            return L10n.t("历史对话", "Saved Chat", lang)
        }
        if workspace.title == "独立对话" {
            return L10n.t("独立对话", "Standalone Chat", lang)
        }
        if workspace.title == "当前网页" {
            return L10n.t("当前网页", "Current Page", lang)
        }
        return workspace.title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label(displayTitle, systemImage: barIcon)
                    .safapiFont(.body, weight: .medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(contextHelpText)

                Spacer(minLength: 4)

                if workspace.isViewingHistoricalOverride {
                    Button(L10n.t("回到当前页", "Current Page", lang)) {
                        workspace.returnToCurrentPage(registry: tabs.registry)
                    }
                    .controlSize(.small)
                    .help(L10n.t("切回当前 Safari 网页或标签页组对应的会话", "Return to the active Safari page or tab group", lang))
                }

                Button {
                    showingHistory.toggle()
                } label: {
                    Label(L10n.t("历史", "History", lang), systemImage: "clock.arrow.circlepath")
                }
                .controlSize(.small)
                .help(L10n.t("查看、搜索、新建或删除历史会话", "Browse, search, or delete past conversations", lang))
                .popover(isPresented: $showingHistory, arrowEdge: .bottom) {
                    ConversationHistoryView(
                        archive: backend.conversations,
                        workspace: workspace,
                        backend: backend,
                        tabs: tabs,
                        onNewConversation: onNewConversation,
                        onClose: { showingHistory = false }
                    )
                }

                if let translator {
                    TopicTranslationMenu(translator: translator, backend: backend, lang: lang)
                }
            }

            HStack(spacing: 6) {
                Text(contextBoundaryText)
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                workspaceFolderMenu
            }

            if let workspaceError, !workspaceError.isEmpty {
                HStack(spacing: 6) {
                    Text(workspaceError)
                        .safapiFont(.small)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button(L10n.t("关闭", "Dismiss", lang)) {
                        self.workspaceError = nil
                    }
                    .controlSize(.mini)
                }
            }

            if let translator, let txStatus = translator.statusMessage, !txStatus.isEmpty {
                HStack(spacing: 6) {
                    if translator.isTranslating {
                        ProgressView().controlSize(.mini)
                    }
                    Text(txStatus)
                        .safapiFont(.small)
                        .foregroundStyle(translator.isTranslating ? SafaPiTheme.accent : .secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if translator.isTranslating {
                        Button(L10n.t("停止", "Stop", lang)) {
                            translator.stopTranslation()
                        }
                        .controlSize(.mini)
                    }
                }
            }

            if let error = backend.conversationError {
                HStack(spacing: 6) {
                    Text(error)
                        .safapiFont(.small)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button(L10n.t("重启连接", "Reconnect", lang)) {
                        Task { await backend.restart() }
                    }
                    .controlSize(.mini)
                }
            } else if backend.isSwitchingConversation && !backend.isRunningConversationInBackground {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(L10n.t("正在同步本页对话…", "Syncing this page's chat…", lang))
                        .safapiFont(.small)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private var contextBoundaryText: String {
        if workspace.isViewingHistoricalOverride {
            return L10n.t("正在看历史记录", "Viewing past chat", lang)
        }
        if workspace.activeNativeTabGroup != nil {
            return L10n.t("同组标签共享对话", "Shared across this Tab Group", lang)
        }
        if tabs.registry.activeTab != nil {
            return L10n.t("本页专属对话", "Chat for this page", lang)
        }
        return L10n.t("自由对话", "Standalone chat", lang)
    }

    private var contextHelpText: String {
        if workspace.isViewingHistoricalOverride {
            return L10n.t(
                "当前正在看一条历史记录；切到别的网页或点“回到当前页”就能恢复同步。",
                "Viewing a saved thread; switch tabs or click Current Page to resume syncing.",
                lang
            )
        }
        if let group = workspace.activeNativeTabGroup {
            return L10n.t(
                "同属于 Safari“\(group)”标签页组的网页会共用这段对话，也可以点“历史”或右上角新建按钮分开。",
                "Tabs inside Safari's \"\(group)\" group share this conversation; use History or the top-right New button (⌘N) to separate.",
                lang
            )
        }
        return L10n.t(
            "每个网页会自动保留各自对应的聊天记录，也可以随时按 ⌘N 或点右上角按钮另开一段。",
            "Each webpage keeps its own thread; press ⌘N or click the top-right New button anytime to start fresh.",
            lang
        )
    }

    @ViewBuilder
    private var workspaceFolderMenu: some View {
        let folderPath = workspace.workspaceFolderPath
        let linkedCount = workspace.linkedTabCount(in: tabs.registry)
        Menu {
            Button(L10n.t(folderPath == nil ? "选择工作区文件夹…" : "更换工作区文件夹…", folderPath == nil ? "Choose Workspace Folder…" : "Change Workspace Folder…", lang)) {
                pickWorkspaceFolder()
            }
            if let folderPath {
                Button(L10n.t("在访达中显示", "Reveal in Finder", lang)) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folderPath)])
                }
                if workspace.activeNativeTabGroup == nil && tabs.registry.activeTab != nil && linkedCount > 1 {
                    Button(L10n.t("将当前页移出此工作区", "Detach Current Tab", lang)) {
                        workspace.detachCurrentTabFromWorkspace(registry: tabs.registry)
                    }
                }
                Divider()
                Button(L10n.t("解绑工作区文件夹", "Unbind Workspace Folder", lang), role: .destructive) {
                    workspaceError = nil
                    workspace.clearWorkspaceFolder()
                }
            }
            let recent = workspace.recentWorkspaceScopes().filter { $0.id != workspace.scopeID }
            if !recent.isEmpty && workspace.activeNativeTabGroup == nil && tabs.registry.activeTab != nil {
                Divider()
                Menu(L10n.t("将当前页并入已有工作区", "Join Recent Workspace", lang)) {
                    ForEach(recent) { rec in
                        let name = rec.workspaceFolderPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? rec.title
                        Button("\(name) (\(rec.title))") {
                            workspaceError = nil
                            workspace.joinCurrentTab(to: rec.id, registry: tabs.registry)
                        }
                    }
                }
            }
        } label: {
            if let folderPath {
                let folderName = URL(fileURLWithPath: folderPath).lastPathComponent
                let displayLabel = linkedCount > 1 ? "\(folderName) (\(linkedCount))" : folderName
                HStack(spacing: 4) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text(displayLabel)
                        .safapiFont(.small, weight: .medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(SafaPiTheme.accent.opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(SafaPiTheme.accent.opacity(0.32), lineWidth: 0.75))
                .foregroundStyle(SafaPiTheme.accent)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 10, weight: .medium))
                    Text(L10n.t("工作区", "Workspace", lang))
                        .safapiFont(.small)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(SafaPiTheme.tint, in: Capsule())
                .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(folderPath.map { WorkspacePathPolicy.displayPath($0) } ?? L10n.t("为当前标签页及其衍生标签绑定本地工作区文件夹", "Bind a local workspace folder to this tab and its derived tabs", lang))
    }

    private func pickWorkspaceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("绑定为工作区", "Bind Workspace", lang)
        if let current = workspace.workspaceFolderPath {
            panel.directoryURL = URL(fileURLWithPath: current)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            workspaceError = nil
            try workspace.bindWorkspaceFolder(url, registry: tabs.registry)
        } catch {
            workspaceError = error.localizedDescription
        }
    }
}

private struct TopicTranslationMenu: View {
    @ObservedObject var translator: PageTranslationController
    @ObservedObject var backend: PiRpcClient
    let lang: ResolvedAppLanguage

    private var buttonLabel: String {
        if translator.isTranslating && translator.totalCount > 0 {
            return L10n.t("译 \(translator.translatedCount)/\(translator.totalCount)", "\(translator.translatedCount)/\(translator.totalCount)", lang)
        }
        switch translator.mode {
        case .off: return L10n.t("翻译", "Translate", lang)
        case .bilingual: return L10n.t("双语", "Bilingual", lang)
        case .replace: return L10n.t("替换", "Replace", lang)
        }
    }

    var body: some View {
        Menu {
            Button {
                translator.switchMode(.bilingual)
            } label: {
                HStack {
                    Text(L10n.t("双语对照翻译", "Bilingual Translate", lang))
                    if translator.mode == .bilingual { Image(systemName: "checkmark") }
                }
            }

            Button {
                translator.switchMode(.replace)
            } label: {
                HStack {
                    Text(L10n.t("直接替换原文", "Replace Original Text", lang))
                    if translator.mode == .replace { Image(systemName: "checkmark") }
                }
            }

            if translator.mode != .off {
                if !translator.isTranslating {
                    Button(L10n.t("翻译整页剩余段落", "Translate Entire Page", lang)) {
                        translator.translateCurrentPage(mode: translator.mode, fullPage: true)
                    }
                }
                Button(L10n.t("还原原文", "Restore Original", lang)) {
                    translator.switchMode(.off)
                }
            }

            if translator.isTranslating {
                Divider()
                Button(L10n.t("停止翻译", "Stop Translation", lang)) {
                    translator.stopTranslation()
                }
            }

            Divider()
            Menu(L10n.t("目标语言：\(translator.targetLanguage.menuLabel(for: lang))", "Target: \(translator.targetLanguage.menuLabel(for: lang))", lang)) {
                ForEach(PageTranslationTargetLanguage.allCases) { target in
                    Button {
                        translator.selectTargetLanguage(target)
                    } label: {
                        HStack {
                            Text(target.menuLabel(for: lang))
                            if translator.targetLanguage == target { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Menu(L10n.t("翻译模型：\(translator.currentModelMenuLabel(for: lang))", "Model: \(translator.currentModelMenuLabel(for: lang))", lang)) {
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
                            translationModelRow(model)
                        }
                    } else {
                        ForEach(groups) { group in
                            Menu(group.displayName) {
                                ForEach(group.models) { model in
                                    translationModelRow(model)
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            Label(buttonLabel, systemImage: "globe")
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .foregroundStyle(translator.mode != .off ? SafaPiTheme.accent : .primary)
        .help(L10n.t("无插件沉浸式网页翻译（支持双语对照或直接替换）", "Plugin-free Immersive Translation (bilingual or replace mode)", lang))
    }

    @ViewBuilder
    private func translationModelRow(_ model: PiModelInfo) -> some View {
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
