import AppKit
import SafariPiCore
import SwiftUI
import UniformTypeIdentifiers

struct PiChatView: View {
    @ObservedObject var piBackend: PiRpcClient
    @ObservedObject var safariBridge: AppleEventsSafariBridge
    @ObservedObject var tabMonitor: SafariTabMonitor
    @ObservedObject var permissions: PermissionsManager
    @Binding var stagedAttachments: [SafariContextAttachment]
    var translator: PageTranslationController? = nil
    var composerFocusNonce: UUID = UUID()
    let onStageAttachment: (SafariContextAttachment) -> Void
    let onOpenTabsPopover: () -> Void
    var onNewConversation: () -> Void = {}
    var onTakeDeferredAttachments: (String) -> [SafariContextAttachment] = { _ in [] }

    @AppStorage("SafaPi.showProcessRecords") private var showProcessRecords = false
    @AppStorage("SafaPi.chatFontSize") private var fontSize = ChatTypography.defaultSize
    @AppStorage("SafaPi.fontFamily") private var fontFamilyRaw = InterfaceFontFamily.system.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    @StateObject private var transcriptCache = TranscriptPresentationCache()
    @State private var scopeDrafts: [String: String] = [:]
    @State private var cancelledScopePreparations: [String: PendingPromptPresentation] = [:]
    @State private var scopeAttachments: [String: [SafariContextAttachment]] = [:]
    @State private var draft: String = ""
    @State private var isCapturingContext: Bool = false
    @State private var captureTask: Task<Void, Never>?
    @State private var captureNonce: UUID?
    @State private var submissionNonce: UUID?
    @State private var isPreparingPrompt: Bool = false
    @State private var pendingPrompt: PendingPromptPresentation?
    @State private var submissionStatus: String?
    @State private var submissionTask: Task<Void, Never>?
    @State private var contextError: SafariContextError?
    @State private var collapsedEntryIds: Set<String> = []
    @State private var historyPage = 0
    @State private var pendingDiscussion: DiscussionMemoryCandidate?
    @State private var usedQuickActionIDs: Set<String> = []
    @State private var isComposerDropTargeted: Bool = false
    private let attachmentStaging = AttachmentStagingService()

    var body: some View {
        VStack(spacing: 0) {
            piControlBar
            Divider()

            SessionBookmarkStrip(
                archive: piBackend.conversations,
                workspace: tabMonitor.workspace,
                backend: piBackend,
                tabs: tabMonitor,
                siteIcons: tabMonitor.siteIcons
            )
            .zIndex(20)
            Divider()

            TopicConversationBar(
                workspace: tabMonitor.workspace,
                backend: piBackend,
                tabs: tabMonitor,
                translator: translator,
                onNewConversation: onNewConversation
            )
            if tabMonitor.workspace.isViewingHistoricalOverride {
                let histRecord = piBackend.conversations.record(
                    for: piBackend.displayedConversationScope,
                    ephemeral: piBackend.archiveIsEphemeral
                )
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11.5))
                    Text(L10n.t("已隔离当前 Safari 网页", "Active Safari page isolated", lang))
                        .safapiFont(.small)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if tabMonitor.registry.activeTab != nil && tabMonitor.workspace.activeNativeTabGroup == nil {
                        Button {
                            tabMonitor.workspace.attachCurrentTabToDisplayedConversation(registry: tabMonitor.registry)
                        } label: {
                            Label(L10n.t("并入当前页", "Include Page", lang), systemImage: "link.badge.plus")
                        }
                        .controlSize(.mini)
                        .help(L10n.t("把 Safari 当前打开的网页并入这段对话，带着历史上下文继续聊", "Attach the current Safari tab to this chat so you can keep talking with both", lang))
                    }
                    if let record = histRecord, let url = record.pageURL, SafariBrowserPolicy.publicWebURL(url) != nil {
                        Button {
                            Task { @MainActor in
                                await tabMonitor.openOrFocusConversation(record: record)
                            }
                        } label: {
                            Label(L10n.t("切到原网页", "Open Page", lang), systemImage: "safari")
                        }
                        .controlSize(.mini)
                        .help(L10n.t("在 Safari 中切换到这段对话对应的原网页标签（若已关闭则重新打开）", "Focus or reopen this chat's source tab in Safari", lang))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            } else {
                ReadingCompanionCard(
                    companion: tabMonitor.companion,
                    tab: tabMonitor.registry.activeTab,
                    icon: tabMonitor.websiteIcon,
                    permitsIcon: tabMonitor.permitsWebsiteIcon,
                    siteIcons: tabMonitor.siteIcons,
                    bridge: safariBridge,
                    showSiteIcon: false,
                    onRetry: { Task { await tabMonitor.retryCurrentPage() } }
                )
            }
            VideoCompanionView(
                companion: tabMonitor.companion,
                tab: tabMonitor.registry.activeTab,
                modelName: piBackend.currentDisplayModelName,
                onTimelineSummary: {
                    triggerQuickAction(PageIntentSuggestions.videoTimelineSummaryAction(language: lang))
                },
                onGenerateChapters: {
                    tabMonitor.companion.requestAutoChaptersRefresh()
                }
            )
            transcriptScrollArea

            if !piBackend.displayedA2UISurfaces.isEmpty {
                Divider()
                A2UISurfaceDeckView(
                    surfaces: piBackend.displayedA2UISurfaces,
                    lang: lang,
                    isSubmitting: isPreparingPrompt || isCapturingContext || piBackend.isSwitchingConversation || piBackend.isStoppingNativeConversation || piBackend.connectionState != .ready,
                    onUpdateData: { surfaceId, path, value in
                        piBackend.updateA2UIDataValue(surfaceId: surfaceId, path: path, value: value)
                    },
                    onDismiss: { surfaceId in
                        piBackend.dismissA2UISurface(surfaceId: surfaceId)
                    },
                    onAction: handleA2UIAction
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            if let dialog = piBackend.displayedExtensionDialog {
                Divider()
                ExtensionUIDialogCard(request: dialog, lang: lang) { value, confirmed, cancelled in
                    piBackend.respondToExtensionDialog(
                        value: value,
                        confirmed: confirmed,
                        cancelled: cancelled
                    )
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }

            Divider()
            composerArea
        }
        .onChange(of: piBackend.conversationGeneration) { _, _ in
            historyPage = 0
            captureTask?.cancel(); captureTask = nil; captureNonce = nil; isCapturingContext = false
            cancelPendingSubmission()
            contextError = nil; pendingDiscussion = nil; usedQuickActionIDs.removeAll()
        }
        .onDisappear {
            captureTask?.cancel(); captureTask = nil; captureNonce = nil; isCapturingContext = false
            cancelPendingSubmission()
        }
        .onChange(of: piBackend.displayedConversationScope) { old, _ in
            cancelPendingSubmission()
            pendingDiscussion = nil; usedQuickActionIDs.removeAll()
            scopeDrafts[old] = draft; scopeAttachments[old] = stagedAttachments
            draft = scopeDrafts[piBackend.displayedConversationScope] ?? ""
            var nextAttachments = scopeAttachments[piBackend.displayedConversationScope] ?? []
            for item in onTakeDeferredAttachments(piBackend.displayedConversationScope) {
                if let idx = nextAttachments.firstIndex(where: { $0.id == item.id }) {
                    nextAttachments[idx] = item
                } else {
                    nextAttachments.append(item)
                }
            }
            stagedAttachments = nextAttachments
            if let pending = cancelledScopePreparations.removeValue(forKey: piBackend.displayedConversationScope) {
                pending.recoverUnsentDraft(scope: piBackend.displayedConversationScope,
                    alreadySubmitted: piBackend.hasLocallySubmittedPrompt(pending.id), draft: &draft, attachments: &stagedAttachments)
            }
        }
        .environment(\.chatFontSize, CGFloat(ChatTypography.clamp(fontSize)))
        .environment(\.interfaceFontFamily, InterfaceFontFamily.from(raw: fontFamilyRaw))
        .background(SafaPiTheme.paper)
        .tint(SafaPiTheme.accent)
        .onChange(of: piBackend.displayedTranscript.isStreaming) { _, streaming in
            if !streaming { finishPendingDiscussion() }
        }
        .environment(\.openURL, OpenURLAction { url in
            tabMonitor.openChatLink(url)
            return .handled
        })
    }

    // MARK: - Model & Thinking Bar

    private var piControlBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(piStatusColor)
                .frame(width: 7, height: 7)

            Menu {
                ForEach(AgentBackendKind.allCases) { kind in
                    let installed = piBackend.detectedBackends[kind] != nil
                    Button {
                        Task { await piBackend.selectBackend(kind) }
                    } label: {
                        HStack {
                            Text(installed ? kind.displayName : L10n.t("\(kind.displayName)（未安装）", "\(kind.displayName) (Not Installed)", lang))
                            if piBackend.activeBackend == kind {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .disabled(!installed)
                }
            } label: {
                HStack(spacing: 3) {
                    Text(piBackend.activeBackend.shortName)
                        .safapiFont(.small, weight: .semibold)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(minHeight: 22)
                .background(Color.secondary.opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(SafaPiTheme.line.opacity(0.55), lineWidth: 0.75))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L10n.t("切换 AI 后端（AGY、Pi 或其他已安装的 ACP 代理）", "Switch AI backend (AGY, Pi, or installed ACP agents)", lang))
            .disabled(!piBackend.maySwitchBackendOrRuntime)

            Menu {
                if piBackend.availableModels.isEmpty {
                    Button(piBackend.connectionState == .ready ? L10n.t("暂无可用模型", "No available models", lang) : L10n.t("连接 \(piBackend.activeBackend.shortName) 并读取模型", "Connect \(piBackend.activeBackend.shortName) & Load Models", lang)) {
                        Task { try? await piBackend.startIfNeeded() }
                    }
                } else {
                    ForEach(PiModelProviderGroup.grouped(piBackend.availableModels,
                        selectedProvider: piBackend.sessionState?.model?.provider)) { group in
                        Menu {
                            ForEach(group.models) { model in
                                Button {
                                    Task { await piBackend.selectModel(model) }
                                } label: {
                                    HStack {
                                        Text(model.displayName)
                                        if piBackend.sessionState?.model?.qualifiedKey == model.qualifiedKey {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Text("\(group.displayName) (\(group.models.count))")
                                if group.provider == piBackend.sessionState?.model?.provider {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(piBackend.currentDisplayModelName(for: lang))
                        .safapiFont(.body, weight: .medium)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .safapiFont(.small)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
                .frame(minHeight: 22)
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)
            .help(L10n.t("按供应商选择模型；勾选为当前运行连接的模型，生成期间保持不变", "Choose model by provider (locked during active generation)", lang))
            .disabled(!piBackend.mayChangeNativeConfiguration)

            if piBackend.availableThinkingLevels.count > 1 {
                Menu {
                    ForEach(piBackend.availableThinkingLevels, id: \.self) { level in
                        Button {
                            Task { await piBackend.selectThinkingLevel(level) }
                        } label: {
                            HStack {
                                Text(L10n.t("思考: \(level)", "Thinking: \(level)", lang))
                                if piBackend.sessionState?.thinkingLevel == level {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(piBackend.sessionState?.thinkingLevel ?? "off")
                        .safapiFont(.small)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .frame(minHeight: 22)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(SafaPiTheme.line.opacity(0.55), lineWidth: 0.75))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.t("切换思考深度，生成期间保持不变", "Adjust reasoning depth", lang))
                .disabled(!piBackend.mayChangeNativeConfiguration)
            }

            Spacer()

            if let note = piBackend.displayedTranscript.activeStatusNote ?? (piBackend.displayedConversationScope == piBackend.conversationScope ? piBackend.extensionStatusText : nil) {
                Text(note)
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                if piBackend.connectionState == .stopped {
                    Task { try? await piBackend.startIfNeeded() }
                } else {
                    piBackend.stop()
                }
            } label: {
                Image(systemName: piBackend.connectionState == .stopped ? "play.circle" : "power")
                    .foregroundStyle(piBackend.connectionState == .stopped ? SafaPiTheme.accent : SafaPiTheme.muted)
                    .frame(minWidth: 24, minHeight: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SafaPiInteractiveButtonStyle())
            .accessibilityLabel(piBackend.connectionState == .stopped ? L10n.t("启动后台进程", "Start backend", lang) : L10n.t("停止后台进程", "Stop backend", lang))
            .help(piBackend.connectionState == .stopped ? L10n.t("启动 \(piBackend.activeBackend.displayName) 后台进程", "Start \(piBackend.activeBackend.displayName)", lang) : L10n.t("停止 \(piBackend.activeBackend.displayName) 后台进程", "Stop \(piBackend.activeBackend.displayName)", lang))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var piStatusColor: Color {
        if piBackend.displayedTranscript.isStreaming {
            return .blue
        }
        switch piBackend.connectionState {
        case .stopped: return .secondary
        case .starting: return .orange
        case .ready: return .green
        case .error: return .red
        }
    }

    // MARK: - Transcript

    private var presentedTranscript: PiChatTranscript {
        pendingPrompt?.project(piBackend.displayedTranscript, currentOrigin: piBackend.captureConversationOrigin(), language: lang) ?? piBackend.displayedTranscript
    }

    private var contextualEmptyMessage: String {
        let status = tabMonitor.companion.proactiveStatus
        let isPreparingOverview = !status.isEmpty && (
            status.contains("准备") || status.contains("生成") || status.contains("读取") || status.contains("等待") ||
            status.contains("Preparing") || status.contains("Generating") || status.contains("Loading") || status.contains("Waiting")
        )
        if isPreparingOverview {
            return L10n.t("正在帮你先看这页，重点马上就来…", "Skimming this page for you, highlights coming right up…", lang)
        }
        if let tab = tabMonitor.registry.activeTab, VideoSite.detect(tab.url) != nil, !tabMonitor.companion.videoActivated {
            return L10n.t("点开播放，我就能边看边给你划重点、发弹幕；现在直接聊这支视频也行。", "Hit play for live notes and danmaku, or ask anything about this video right now.", lang)
        }
        return L10n.t("逛到哪，聊到哪。想看总结、划重点，或者有哪段没看懂，直接问我就行。", "Read anything, ask anything. Want the gist, key takeaways, or a plain breakdown? Just ask.", lang)
    }

    private var inlineThinkingActivity: String? {
        if let label = pendingPrompt?.stage.label(for: lang) {
            return label
        }
        if isPreparingPrompt, let submissionStatus {
            return submissionStatus
        }
        if pendingPrompt == nil, submissionStatus == nil, piBackend.analysisPhase == "running", !piBackend.analysisStatus.isEmpty {
            return piBackend.analysisStatus
        }
        return piBackend.displayedTranscript.inlineThinkingActivityLabel(isPreparingPrompt: isPreparingPrompt, language: lang)
    }

    private var transcriptScrollArea: some View {
        let transcript = presentedTranscript
        return ChatTranscriptView(
            payload: ChatTranscriptPayload(transcript: transcript,
                scopeKey: piBackend.displayedConversationScope + "/" + piBackend.conversationGeneration.uuidString,
                fontSize: fontSize, fontFamily: InterfaceFontFamily.from(raw: fontFamilyRaw),
                language: lang.rawValue,
                showProcessRecords: showProcessRecords, collapsed: collapsedEntryIds,
                emptyMessage: contextualEmptyMessage,
                emptyWarning: piBackend.detectedPiPath == nil ? L10n.t("未检测到本地 \(piBackend.activeBackend.displayName) 命令，请先确认已安装并配置好认证，或在顶部切换其他后端。", "Local \(piBackend.activeBackend.displayName) CLI not detected; verify installation or switch backend above.", lang) : nil,
                liveActivity: inlineThinkingActivity,
                cache: transcriptCache, page: historyPage),
            originals: transcript.entries,
            onLink: tabMonitor.openChatLink,
            onQuote: { entry in
                guard !piBackend.isSwitchingConversation else { return }
                onStageAttachment(.chatQuote(role: entry.role == .user ? L10n.t("你", "You", lang) : "SafaPi", text: entry.plainText))
            },
            onToggleCollapse: { id in
                if !collapsedEntryIds.insert(id).inserted { collapsedEntryIds.remove(id) }
            },
            onHistoryPage: { historyPage = max(0, $0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Composer

    private var composerArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            if piBackend.isRunningConversationInBackground {
                HStack(spacing: 6) {
                    Text(piBackend.backgroundConversationStatus)
                        .safapiFont(.small).foregroundStyle(SafaPiTheme.muted)
                    Spacer(minLength: 0)
                    Button(L10n.t("去看看", "View", lang)) {
                        tabMonitor.workspace.selectHistoricalConversation(piBackend.conversationScope, registry: tabMonitor.registry)
                    }.controlSize(.small)
                    Button(L10n.t("停止", "Stop", lang)) { stopNativeRun() }
                        .controlSize(.small).disabled(piBackend.isStoppingNativeConversation)
                        .help(L10n.t("停止上一页的回答，不会清空这里输入的内容", "Stop the other page's reply without clearing your input", lang))
                }
            }
            if !isPreparingPrompt, let status = submissionStatus, !status.isEmpty {
                Text(status)
                    .safapiFont(.small)
                    .foregroundStyle(SafaPiTheme.muted)
                    .lineLimit(2)
            }
            if !piBackend.isSwitchingConversation, !piBackend.analysisStatus.isEmpty, piBackend.analysisPhase != "running" {
                Text(piBackend.analysisStatus).safapiFont(.small).foregroundStyle(SafaPiTheme.muted).textSelection(.enabled)
            }
            if let contextError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .safapiFont()
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(contextError.localizedMessage(for: lang))
                            .safapiFont(.small)
                            .foregroundStyle(.secondary)
                        if contextError == .javascriptFromAppleEventsDisabled {
                            Button(L10n.t("改附当前页链接", "Attach Link Only", lang)) {
                                self.contextError = nil
                                startAttachmentCapture(body: false)
                            }
                            .controlSize(.mini)
                        }
                    }
                    Spacer()
                    Button {
                        self.contextError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .safapiFont(.small)
                            .frame(minWidth: 20, minHeight: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SafaPiInteractiveButtonStyle())
                    .accessibilityLabel(L10n.t("关闭提示", "Dismiss notice", lang))
                }
                .padding(8)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if !stagedAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(stagedAttachments) { item in
                            let summary = item.summary(for: lang)
                            HStack(spacing: 4) {
                                if case .localFile(let file) = item,
                                   (file.kind == .image || file.kind == .video),
                                   let thumbPath = file.previewImagePaths.first,
                                   let nsThumb = NSImage(contentsOfFile: thumbPath) {
                                    Image(nsImage: nsThumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 18, height: 18)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                } else {
                                    Image(systemName: iconName(for: summary.kind))
                                        .safapiFont(.small)
                                }
                                Text(summary.label)
                                    .safapiFont(.small)
                                    .lineLimit(1)
                                Button {
                                    stagedAttachments.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .safapiFont(.small)
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 20, minHeight: 20)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(SafaPiInteractiveButtonStyle())
                                .accessibilityLabel(L10n.t("移除附件", "Remove attachment", lang))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(SafaPiTheme.accent.opacity(0.11), in: Capsule())
                            .overlay(Capsule().stroke(SafaPiTheme.accent.opacity(0.32), lineWidth: 0.75))
                            .help(attachmentTooltip(for: item))
                        }
                    }
                }
            }

            if !piBackend.displayedTranscript.isStreaming, !isPreparingPrompt, !piBackend.isSwitchingConversation {
                QuickActionSuggestionsBar(
                    companion: tabMonitor.companion,
                    sitePacks: tabMonitor.sitePacks,
                    activeTab: tabMonitor.registry.activeTab,
                    permissionMode: tabMonitor.permissionMode,
                    isScanningChapter: tabMonitor.isScanningCanvasChapter,
                    usedActionIDs: usedQuickActionIDs,
                    onSelect: triggerQuickAction
                )
            }

            VStack(spacing: 4) {
                ChatComposerField(
                    text: $draft,
                    focusNonce: composerFocusNonce,
                    placeholder: piBackend.displayedTranscript.isStreaming
                        ? L10n.t("顺着往下问…", "Ask a follow-up…", lang)
                        : L10n.t("想聊点什么？可粘贴截图或拖入文件/文件夹…", "Ask anything, paste screenshots, or drop files/folders…", lang),
                    onPasteImages: { handlePastedImages($0) },
                    onDropOrPasteFiles: { handleDroppedOrPickedURLs($0) },
                    onDragHoverChanged: { isComposerDropTargeted = $0 }
                ) { mode in
                    submitDraft(streamingBehavior: mode == .steer ? .steer : nil)
                }
                HStack(alignment: .center, spacing: 8) {
                    Menu {
                        Button(L10n.t("上传图片或文件…", "Attach Images or Files…", lang)) { openAttachmentFilePicker() }
                        Button(L10n.t("绑定工作区文件夹…", "Bind Workspace Folder…", lang)) { openWorkspaceFolderPicker() }
                        Divider()
                        Button(L10n.t("加入当前选中文字 (⌥⇧A)", "Add Current Selection (⌥⇧A)", lang)) { startSelectionCapture() }
                        Button(L10n.t("添加当前页引用", "Attach Page Excerpt", lang)) { startAttachmentCapture(body: true) }
                        Button(L10n.t("添加网页链接", "Attach Page Link", lang)) { startAttachmentCapture(body: false) }
                        Button(L10n.t("浏览标签页", "Browse Safari Tabs", lang), action: onOpenTabsPopover)
                    } label: {
                        Group {
                            if isCapturingContext { ProgressView().controlSize(.small) }
                            else { Image(systemName: "plus").font(.system(size: 15, weight: .medium)) }
                        }.frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L10n.t("添加", "Attach", lang))
                    .help(L10n.t("上传图片/文件、绑定工作区或添加网页引用", "Attach images/files, bind workspace, or attach webpage context", lang))
                    .disabled(piBackend.isSwitchingConversation || piBackend.isStoppingNativeConversation)

                    Menu {
                        ForEach(AgentPermissionMode.allCases) { mode in
                            Button {
                                tabMonitor.permissionMode = mode
                            } label: {
                                Label(mode.label(for: lang), systemImage: mode == tabMonitor.permissionMode ? "checkmark" : mode.icon)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: tabMonitor.permissionMode.icon)
                                .font(.system(size: 11, weight: .medium))
                            Text(tabMonitor.permissionMode.label(for: lang))
                                .safapiFont(.small, weight: .medium)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            Capsule().fill(tabMonitor.permissionMode == .browserControl ? SafaPiTheme.accent.opacity(0.12) : SafaPiTheme.tint)
                        )
                        .overlay(
                            Capsule().stroke(tabMonitor.permissionMode == .browserControl ? SafaPiTheme.accent.opacity(0.35) : SafaPiTheme.line, lineWidth: 0.75)
                        )
                        .foregroundStyle(tabMonitor.permissionMode == .browserControl ? SafaPiTheme.accent : .primary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel(L10n.t("助手权限模式", "Assistant permission mode", lang))
                    .help(tabMonitor.permissionMode.summary(for: lang))

                    Spacer(minLength: 0)
                    if piBackend.displayedTranscript.isStreaming || isPreparingPrompt {
                        if !isPreparingPrompt && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button { submitDraft(streamingBehavior: .followUp) } label: {
                                Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 28)
                            }
                            .buttonStyle(SafaPiInteractiveButtonStyle())
                            .disabled(piBackend.isStoppingNativeConversation)
                            .accessibilityLabel(L10n.t("排队追问", "Queue follow-up", lang))
                            .help(L10n.t("排队追问", "Queue follow-up", lang))
                        }
                        Button {
                            cancelPendingSubmission(restoreDraft: true); tabMonitor.pauseOperations()
                            stopNativeRun()
                        } label: {
                            Image(systemName: "stop.fill").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SafaPiTheme.error).frame(width: 28, height: 28)
                                .background(SafaPiTheme.tint, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(SafaPiInteractiveButtonStyle())
                        .disabled(piBackend.isStoppingNativeConversation)
                        .accessibilityLabel(L10n.t("停止当前生成", "Stop generating", lang))
                        .help(L10n.t("停止当前生成", "Stop generating", lang))
                    } else {
                        Button { submitDraft() } label: {
                            Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(canSend ? SafaPiTheme.onAccent : SafaPiTheme.muted)
                                .frame(width: 28, height: 28)
                                .background(canSend ? SafaPiTheme.accent : SafaPiTheme.tint, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(SafaPiInteractiveButtonStyle())
                        .disabled(!canSend)
                        .accessibilityLabel(L10n.t("发送", "Send", lang))
                        .help(L10n.t("发送 (Enter)", "Send (Enter)", lang))
                    }
                }.padding(.horizontal, 6).padding(.bottom, 4)
            }
            .padding(5)
            .background(SafaPiTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(isComposerDropTargeted ? SafaPiTheme.accent : SafaPiTheme.line, lineWidth: isComposerDropTargeted ? 1.5 : 1))
            .onDrop(of: [.fileURL], isTargeted: $isComposerDropTargeted) { providers in
                loadDroppedFileURLs(from: providers)
            }
        }
        .padding(10)
        .background(SafaPiTheme.paper)
    }

    private var canSend: Bool {
        !piBackend.isSwitchingConversation && !piBackend.isStoppingNativeConversation && !isPreparingPrompt && !isCapturingContext && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !stagedAttachments.isEmpty)
    }

    private func attachmentTooltip(for item: SafariContextAttachment) -> String {
        switch item {
        case .webSelection(let text, let title, _):
            let header = title.isEmpty ? "" : "\(title)\n"
            return header + String(text.prefix(400))
        case .tabMetadata(let tab):
            return "\(tab.title)\n\(tab.url)"
        case .pageContent(let page):
            return "\(page.title)\n\(page.url)"
        case .workspaceTabs(let tabs):
            return tabs.prefix(8).map(\.title).joined(separator: "\n")
        case .chatQuote(_, let text):
            return String(text.prefix(400))
        case .localFile(let file):
            return "\(file.fileName)\n\(file.summaryDetail(for: lang))\n\(WorkspacePathPolicy.displayPath(file.stagedPath))"
        }
    }

    private func iconName(for kind: ChatAttachmentSummary.Kind) -> String {
        switch kind {
        case .tabLink: return "link"
        case .pageBody: return "doc.text"
        case .workspaceTabs: return "square.stack"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .file: return "doc"
        }
    }

    // MARK: - Actions

    private func cancelPendingSubmission(restoreDraft: Bool = false) {
        let cancelled = pendingPrompt
        submissionTask?.cancel(); submissionTask = nil; submissionNonce = nil
        if let cancelled {
            if cancelled.origin.scope != piBackend.displayedConversationScope,
               !piBackend.hasLocallySubmittedPrompt(cancelled.id) {
                cancelledScopePreparations[cancelled.origin.scope] = cancelled
            }
            piBackend.endManualPromptPreparation(id: cancelled.id)
            if restoreDraft {
                cancelled.restoreDraftIfUnused(draft: &draft, attachments: &stagedAttachments, currentOrigin: piBackend.captureConversationOrigin())
            }
        }
        pendingPrompt = nil; isPreparingPrompt = false; submissionStatus = nil
        pendingDiscussion = nil
    }

    private func stopNativeRun() {
        // Freeze the click's target before the asynchronous task can observe a new turn.
        guard let target = piBackend.captureNativeStopTarget() else { return }
        Task { await piBackend.abortCurrentRun(target: target) }
    }

    private func triggerQuickAction(_ action: ChatQuickAction) {
        if action.id == PageIntentSuggestions.persistentClearHighlightsActionID {
            Task { await tabMonitor.companion.clearPageHighlights() }
            return
        }
        if action.id == PageIntentSuggestions.persistentScanChapterActionID {
            Task { await tabMonitor.scanCurrentWeReadChapterManually() }
            return
        }
        if let rawA2UI = action.a2uiSurfaceJSON,
           let payload = try? JSONSerialization.jsonObject(with: Data(rawA2UI.utf8)) as? [String: Any] {
            _ = piBackend.applyA2UIBridgeOperation(payload, scope: piBackend.displayedConversationScope)
            return
        }
        guard !piBackend.isSwitchingConversation, !piBackend.isStoppingNativeConversation, !isPreparingPrompt, !isCapturingContext else { return }
        if action.id == "local-video-timeline-summary" || action.id.hasSuffix("-timeline") {
            triggerTimelineSummary(action: action)
            return
        }
        if action.id != PageIntentSuggestions.persistentHighlightActionID {
            usedQuickActionIDs.insert(action.id)
        }
        let extra = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let composed = extra.isEmpty ? action.prompt : "\(action.prompt)\n\n\(L10n.t("补充说明：", "Additional note: ", lang))\(extra)"
        submitDraft(overrideText: composed, displayText: extra.isEmpty ? action.label : nil)
    }

    private func triggerTimelineSummary(action: ChatQuickAction) {
        let extra = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let tab = tabMonitor.registry.activeTab
        let sourceTitle = tab?.title ?? ""
        let sourceURL = tab?.url ?? ""
        if extra.isEmpty && !piBackend.displayedTranscript.isStreaming,
           let origin = piBackend.captureConversationOrigin() {
            if let preloaded = tabMonitor.companion.preloadedTimelineSummary,
               piBackend.deliverPreloadedTimelineSummary(
                   userDisplayText: action.label,
                   summary: preloaded,
                   model: tabMonitor.companion.preloadedTimelineSummaryModel,
                   sourceTitle: sourceTitle,
                   sourceURL: sourceURL,
                   expectedOrigin: origin
               ) {
                usedQuickActionIDs.insert(action.id)
                return
            }
            if tabMonitor.companion.videoChaptersLoading {
                usedQuickActionIDs.insert(action.id)
                let nonce = UUID(); submissionNonce = nonce
                isPreparingPrompt = true
                submissionStatus = L10n.t("正在完成时间轴总结预加载…", "Finishing timeline summary preload…", lang)
                submissionTask = Task {
                    let deadline = Date().addingTimeInterval(12)
                    while Date() < deadline && !Task.isCancelled && submissionNonce == nonce && piBackend.acceptsConversationOrigin(origin) {
                        if let preloaded = tabMonitor.companion.preloadedTimelineSummary {
                            if submissionNonce == nonce {
                                isPreparingPrompt = false; submissionStatus = nil; submissionTask = nil; submissionNonce = nil
                            }
                            if piBackend.deliverPreloadedTimelineSummary(
                                userDisplayText: action.label,
                                summary: preloaded,
                                model: tabMonitor.companion.preloadedTimelineSummaryModel,
                                sourceTitle: sourceTitle,
                                sourceURL: sourceURL,
                                expectedOrigin: origin
                            ) {
                                return
                            }
                            break
                        }
                        if !tabMonitor.companion.videoChaptersLoading { break }
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                    guard !Task.isCancelled, submissionNonce == nonce else { return }
                    isPreparingPrompt = false; submissionStatus = nil; submissionTask = nil; submissionNonce = nil
                    guard piBackend.acceptsConversationOrigin(origin) else { return }
                    submitDraft(overrideText: action.prompt, displayText: action.label)
                }
                return
            }
        }
        usedQuickActionIDs.insert(action.id)
        let composed = extra.isEmpty ? action.prompt : "\(action.prompt)\n\n\(L10n.t("补充说明：", "Additional note: ", lang))\(extra)"
        submitDraft(overrideText: composed, displayText: extra.isEmpty ? action.label : nil)
    }

    private func submitDraft(streamingBehavior: PiStreamingBehavior? = nil, overrideText: String? = nil, displayText: String? = nil) {
        let effectiveText = overrideText ?? draft
        let hasPayload = !effectiveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !stagedAttachments.isEmpty
        guard hasPayload, !isPreparingPrompt, !isCapturingContext, !piBackend.isSwitchingConversation, !piBackend.isStoppingNativeConversation else { return }
        historyPage = 0
        piBackend.cancelCompanionIntro()
        guard let origin = piBackend.captureConversationOrigin() else {
            submissionStatus = L10n.t("聊天连接尚未就绪，请连接后重试。", "Backend connection is not ready; connect and try again.", lang)
            return
        }
        let pending = PendingPromptPresentation(origin: origin, text: effectiveText, attachments: stagedAttachments)
        guard piBackend.beginManualPromptPreparation(id: pending.id, origin: origin) else { return }
        let nonce = UUID(); submissionNonce = nonce
        // Clear the composer synchronously on submit so the message immediately moves into the transcript.
        draft = ""
        stagedAttachments = []
        pendingPrompt = pending; submissionStatus = nil; contextError = nil
        isPreparingPrompt = true
        tabMonitor.resumeOperations()
        submissionTask = Task {
            var accepted = false
            defer {
                piBackend.endManualPromptPreparation(id: pending.id)
                if submissionNonce == nonce {
                    if !accepted {
                        pending.restoreDraftIfUnused(draft: &draft, attachments: &stagedAttachments, currentOrigin: piBackend.captureConversationOrigin())
                    }
                    pendingPrompt = nil; isPreparingPrompt = false; submissionTask = nil; submissionNonce = nil
                }
            }
            guard let context = await pending.prepare(currentOrigin: piBackend.captureConversationOrigin, operation: {
                await tabMonitor.contextForPrompt(existing: pending.attachments)
            }), submissionNonce == nonce else { return }
            pendingPrompt?.stage = .sending
            // Freeze before the ACK await, not from whichever page is frontmost when it returns.
            let discussion = tabMonitor.registry.activeTab.map {
                DiscussionMemoryCandidate(url: $0.url, scope: origin.scope, question: pending.text, startedAt: Date(), title: $0.title)
            }
            accepted = await piBackend.sendPrompt(
                userText: pending.text,
                displayText: displayText,
                attachments: context.attachments,
                displayedAttachments: pending.attachments,
                awarenessHeader: context.awareness,
                streamingBehavior: streamingBehavior,
                expectedScope: origin.scope,
                expectedOrigin: origin,
                localMessageID: pending.id
            )
            guard !Task.isCancelled, submissionNonce == nonce, piBackend.acceptsConversationOrigin(origin) else { return }
            if accepted {
                pendingDiscussion = discussion // Preview alone is never a memory candidate.
                finishPendingDiscussion()
            } else {
                pendingDiscussion = nil
            }
        }
    }

    private func handleA2UIAction(surface: A2UISurface, label: String, action: A2UIActionSpec) -> A2UISurfaceActionFeedback? {
        if let localKind = action.localKind {
            switch localKind {
            case .dismiss:
                piBackend.dismissA2UISurface(surfaceId: surface.id)
                return nil
            case .copyText:
                let resolved = action.resolvedContext(in: surface.dataModel)["text"]?.stringValue
                    ?? surface.dataModel["copyText"]?.stringValue
                    ?? ""
                guard !resolved.isEmpty else {
                    return A2UISurfaceActionFeedback(text: L10n.t("没有可复制的文本内容。", "Nothing to copy.", lang), isError: true)
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(resolved, forType: .string)
                return A2UISurfaceActionFeedback(text: L10n.t("已复制到剪贴板。", "Copied to clipboard.", lang), isError: false)
            case .openURL:
                do {
                    let url = try action.validatedPublicURL(in: surface.dataModel)
                    tabMonitor.openChatLink(url)
                    return nil
                } catch {
                    return A2UISurfaceActionFeedback(text: L10n.t("仅允许打开公开 http(s) 网页。", "Only public http(s) links are allowed.", lang), isError: true)
                }
            }
        }
        guard !isPreparingPrompt,
              !isCapturingContext,
              !piBackend.isSwitchingConversation,
              !piBackend.isStoppingNativeConversation,
              piBackend.connectionState == .ready,
              piBackend.captureConversationOrigin() != nil,
              let dispatched = piBackend.a2uiStore.formatUserAction(
                scope: piBackend.displayedConversationScope,
                surfaceId: surface.id,
                buttonLabel: label,
                action: action,
                language: lang
              ) else {
            return nil
        }
        submitDraft(
            streamingBehavior: piBackend.displayedTranscript.isStreaming ? .followUp : nil,
            overrideText: dispatched.agentPrompt,
            displayText: dispatched.displayText
        )
        if action.dismissOnSubmit {
            piBackend.dismissA2UISurface(surfaceId: surface.id)
        }
        return nil
    }

    private func finishPendingDiscussion() {
        guard !piBackend.isSwitchingConversation, !piBackend.displayedTranscript.isStreaming, let candidate = pendingDiscussion else { return }
        guard let answer = candidate.completedAnswer(in: piBackend.displayedTranscript, currentScope: piBackend.displayedConversationScope) else { return }
        pendingDiscussion = nil
        tabMonitor.companion.rememberDiscussion(url: candidate.url, question: candidate.question, answer: answer, scope: candidate.scope, title: candidate.title)
    }

    private func startSelectionCapture() {
        guard !isCapturingContext, let origin = piBackend.captureConversationOrigin() else { return }
        let nonce = UUID(); captureNonce = nonce; isCapturingContext = true; contextError = nil
        captureTask = Task {
            defer { if captureNonce == nonce { isCapturingContext = false; captureTask = nil; captureNonce = nil } }
            do {
                let attachment = try await ScopedAttachmentCapture.run(origin: origin, current: piBackend.captureConversationOrigin) {
                    guard let captured = try await tabMonitor.captureActiveSelection(includeLive: true) else {
                        throw SafariContextError.executionFailed(L10n.t(
                            "当前 Safari 页面没有选中文字；可在网页划词后点击浮现的“π 加入 SafaPi”或按 ⌥⇧A。",
                            "No text selected in Safari. Select text on the page and click the floating \"π Add\" pill or press ⌥⇧A.",
                            lang
                        ))
                    }
                    return captured
                }
                guard captureNonce == nonce, let attachment else { return }
                onStageAttachment(attachment)
            } catch {
                guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
                contextError = (error as? SafariContextError) ?? .executionFailed(error.localizedDescription)
            }
        }
    }

    private func startAttachmentCapture(body: Bool) {
        guard !isCapturingContext, let origin = piBackend.captureConversationOrigin() else { return }
        let nonce = UUID(); captureNonce = nonce; isCapturingContext = true; contextError = nil
        captureTask = Task {
            defer { if captureNonce == nonce { isCapturingContext = false; captureTask = nil; captureNonce = nil } }
            do {
                let attachment = try await ScopedAttachmentCapture.run(origin: origin, current: piBackend.captureConversationOrigin) {
                    let tab = try await safariBridge.fetchActiveTabMetadata()
                    if body {
                        let page = try await safariBridge.fetchPageContent(windowId: tab.windowId, tabIndex: tab.tabIndex, expectedURL: tab.url)
                        return .pageContent(page)
                    }
                    return .tabMetadata(tab)
                }
                guard captureNonce == nonce, let attachment else { return }
                onStageAttachment(attachment)
            } catch {
                guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
                contextError = (error as? SafariContextError) ?? .executionFailed(error.localizedDescription)
            }
        }
    }

    private func openAttachmentFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = L10n.t("加入附件", "Attach", lang)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        handleDroppedOrPickedURLs(panel.urls)
    }

    private func openWorkspaceFolderPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("绑定为工作区", "Bind Workspace", lang)
        if let current = tabMonitor.workspace.workspaceFolderPath {
            panel.directoryURL = URL(fileURLWithPath: current)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            contextError = nil
            try tabMonitor.workspace.bindWorkspaceFolder(url, registry: tabMonitor.registry)
        } catch {
            contextError = .executionFailed(error.localizedDescription)
        }
    }

    private func loadDroppedFileURLs(from providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                handleDroppedOrPickedURLs(urls)
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let data = item as? Data,
                          let str = String(data: data, encoding: .utf8),
                          let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func handleDroppedOrPickedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, let single = urls.first {
            let rv = try? single.resourceValues(forKeys: [.isDirectoryKey])
            if rv?.isDirectory == true {
                do {
                    contextError = nil
                    try tabMonitor.workspace.bindWorkspaceFolder(single, registry: tabMonitor.registry)
                } catch {
                    contextError = .executionFailed(error.localizedDescription)
                }
                return
            }
        }
        guard !isCapturingContext, let origin = piBackend.captureConversationOrigin() else { return }
        let nonce = UUID(); captureNonce = nonce; isCapturingContext = true; contextError = nil
        let workspaceRoot = tabMonitor.workspace.workspaceFolderPath.map { URL(fileURLWithPath: $0) }
        let staging = attachmentStaging
        captureTask = Task {
            defer { if captureNonce == nonce { isCapturingContext = false; captureTask = nil; captureNonce = nil } }
            do {
                let staged = try await staging.stageFiles(urls, scopeID: origin.scope, workspaceRoot: workspaceRoot)
                guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
                for item in staged {
                    onStageAttachment(.localFile(item))
                }
            } catch {
                guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
                contextError = .executionFailed(error.localizedDescription)
            }
        }
    }

    private func handlePastedImages(_ images: [NSImage]) {
        guard !images.isEmpty, !isCapturingContext, let origin = piBackend.captureConversationOrigin() else { return }
        let nonce = UUID(); captureNonce = nonce; isCapturingContext = true; contextError = nil
        let staging = attachmentStaging
        captureTask = Task {
            defer { if captureNonce == nonce { isCapturingContext = false; captureTask = nil; captureNonce = nil } }
            do {
                var staged: [LocalFileAttachment] = []
                for img in images {
                    staged.append(try await staging.stagePastedImage(img, scopeID: origin.scope))
                }
                guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
                for item in staged {
                    onStageAttachment(.localFile(item))
                }
            } catch {
                guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
                contextError = .executionFailed(error.localizedDescription)
            }
        }
    }
}

// MARK: - Extension dialogs

private struct ExtensionUIDialogCard: View {
    let request: PiExtensionUIRequest
    let lang: ResolvedAppLanguage
    let onRespond: (_ value: String?, _ confirmed: Bool?, _ cancelled: Bool) -> Void

    @State private var inputText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = request.title, !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            if let msg = request.message, !msg.isEmpty {
                if request.id.hasPrefix("host-confirm-") {
                    Text(msg)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SafaPiTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                } else {
                    Text(msg)
                        .safapiFont()
                        .foregroundStyle(.secondary)
                }
            }

            switch request.method {
            case "confirm":
                HStack(spacing: 8) {
                    Button(request.id.hasPrefix("host-confirm-") ? L10n.t("允许执行", "Allow", lang) : L10n.t("确认", "Allow", lang)) {
                        onRespond(nil, true, false)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button(L10n.t("拒绝", "Deny", lang)) { onRespond(nil, false, false) }
                        .controlSize(.small)
                    if !request.id.hasPrefix("host-confirm-") {
                        Button(L10n.t("取消", "Cancel", lang)) { onRespond(nil, nil, true) }
                            .controlSize(.small)
                    }
                }

            case "select":
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(request.options, id: \.self) { option in
                        Button(option) {
                            onRespond(option, nil, false)
                        }
                        .controlSize(.small)
                    }
                    Button(L10n.t("取消", "Cancel", lang)) { onRespond(nil, nil, true) }
                        .controlSize(.mini)
                        .foregroundStyle(.secondary)
                }

            default:
                TextField(request.placeholder ?? L10n.t("请输入…", "Enter value…", lang), text: $inputText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onAppear {
                        if inputText.isEmpty, let prefill = request.prefill {
                            inputText = prefill
                        }
                    }
                HStack(spacing: 8) {
                    Button(L10n.t("提交", "Submit", lang)) { onRespond(inputText, nil, false) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(L10n.t("取消", "Cancel", lang)) { onRespond(nil, nil, true) }
                        .controlSize(.small)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct QuickActionSuggestionsBar: View {
    @ObservedObject var companion: ReadingCompanion
    @ObservedObject var sitePacks: SitePackManager
    let activeTab: TrackedTabInfo?
    let permissionMode: AgentPermissionMode
    let isScanningChapter: Bool
    let usedActionIDs: Set<String>
    let onSelect: (ChatQuickAction) -> Void
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    private var actions: [ChatQuickAction] {
        let pageKind = activeTab.flatMap { tab in
            companion.snapshot["url"] as? String == tab.url ? (companion.snapshot["kind"] as? String) : nil
        } ?? "web"
        let packActions: [ChatQuickAction]
        if let tab = activeTab,
           let pack = sitePacks.matchedPack(
            for: tab.url,
            title: tab.title,
            pageKind: pageKind,
            hasVideo: companion.hasVideo
           ) {
            packActions = pack.quickActions.map { $0.toChatQuickAction(packID: pack.id, language: lang) }
        } else {
            packActions = []
        }

        let base: [ChatQuickAction]
        if !companion.aiSuggestedActions.isEmpty {
            let a2uiChips = packActions.filter { $0.a2uiSurfaceJSON != nil }
            base = a2uiChips + companion.aiSuggestedActions
        } else if !packActions.isEmpty {
            base = packActions
        } else if let tab = activeTab {
            base = PageIntentSuggestions.localSuggestions(
                url: tab.url,
                title: tab.title,
                pageKind: pageKind,
                hasVideo: companion.hasVideo,
                isLiveUpdating: companion.isLiveUpdatingPage,
                language: lang
            )
        } else {
            base = []
        }

        let supportsHighlight = companion.pageHighlightsEnabled
            && permissionMode.allows(operation: "highlight_page")
            && (activeTab.map {
                PageIntentSuggestions.supportsPageHighlight(url: $0.url, pageKind: pageKind, hasVideo: companion.hasVideo)
            } ?? false)

        let filteredBase = base.filter { action in
            guard !usedActionIDs.contains(action.id) else { return false }
            if supportsHighlight && action.id.hasSuffix("-highlight-page") { return false }
            return true
        }

        guard supportsHighlight else { return filteredBase }

        let starterA2UI = filteredBase.filter { $0.a2uiSurfaceJSON != nil }
        let remaining = filteredBase.filter { $0.a2uiSurfaceJSON == nil }
        var persistent: [ChatQuickAction] = [
            PageIntentSuggestions.highlightPageAction(activeCount: companion.activeHighlightsCount, language: lang)
        ]
        if companion.hasCanvasReader {
            persistent.append(PageIntentSuggestions.scanChapterAction(
                scannedScreens: companion.canvasChapterScreensCount,
                isComplete: companion.canvasChapterComplete,
                isScanning: isScanningChapter,
                language: lang
            ))
        }
        if companion.activeHighlightsCount > 0 {
            persistent.append(PageIntentSuggestions.clearHighlightsAction(language: lang))
        }
        return starterA2UI + persistent + remaining
    }

    var body: some View {
        if !actions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(actions) { action in
                        let isHighlightedChip = (action.id == PageIntentSuggestions.persistentHighlightActionID && companion.activeHighlightsCount > 0)
                            || (action.id == PageIntentSuggestions.persistentScanChapterActionID && (companion.canvasChapterComplete || isScanningChapter))
                        Button {
                            onSelect(action)
                        } label: {
                            HStack(spacing: 4) {
                                let chipIcon = (action.id == "local-video-timeline-summary" && companion.preloadedTimelineSummary != nil) ? "bolt.fill" : action.icon
                                Image(systemName: chipIcon)
                                    .safapiFont(.small)
                                    .foregroundStyle((action.source == .ai || isHighlightedChip) ? SafaPiTheme.accent : .secondary)
                                Text(action.label)
                                    .safapiFont(.small, weight: .medium)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill((action.source == .ai || isHighlightedChip) ? SafaPiTheme.accent.opacity(0.10) : SafaPiTheme.surface)
                            )
                            .overlay(
                                Capsule().stroke((action.source == .ai || isHighlightedChip) ? SafaPiTheme.accent.opacity(0.28) : SafaPiTheme.line, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(action.id == PageIntentSuggestions.persistentClearHighlightsActionID
                              ? L10n.t("立即清除当前网页上的所有重点高亮与浮标批注", "Immediately clear all highlights and margin notes on this webpage", lang)
                              : (action.id == PageIntentSuggestions.persistentScanChapterActionID
                                 ? L10n.t("本机视觉扫读当前整个章节并自动回到原页（不发往大模型，扫完即可整章总结与追问）", "Scan the full active chapter locally with Apple Vision OCR and return to your current page", lang)
                                 : (action.requiresClarification
                                 ? L10n.t("先读取内容并向你确认意图，再动笔", "Reads content and clarifies your intent before writing", lang)
                                 : action.prompt)))
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }
}
