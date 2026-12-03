import AppKit
import SafariPiCore
import SwiftUI

struct PiChatView: View {
    @ObservedObject var piBackend: PiRpcClient
    @ObservedObject var safariBridge: AppleEventsSafariBridge
    @ObservedObject var tabMonitor: SafariTabMonitor
    @ObservedObject var permissions: PermissionsManager
    @Binding var stagedAttachments: [SafariContextAttachment]
    let onStageAttachment: (SafariContextAttachment) -> Void
    let onOpenTabsPopover: () -> Void
    var onNewConversation: () -> Void = {}
    var onTakeDeferredAttachments: (String) -> [SafariContextAttachment] = { _ in [] }

    @AppStorage("SafaPi.showProcessRecords") private var showProcessRecords = false
    @AppStorage("SafaPi.chatFontSize") private var fontSize = ChatTypography.defaultSize
    @AppStorage("SafaPi.fontFamily") private var fontFamilyRaw = InterfaceFontFamily.system.rawValue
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

    var body: some View {
        VStack(spacing: 0) {
            piControlBar
            Divider()

            TopicConversationBar(
                workspace: tabMonitor.workspace,
                backend: piBackend,
                tabs: tabMonitor,
                onNewConversation: onNewConversation
            )
            ReadingCompanionCard(companion: tabMonitor.companion, tab: tabMonitor.registry.activeTab,
                                 icon: tabMonitor.websiteIcon, permitsIcon: tabMonitor.permitsWebsiteIcon,
                                 onRetry: { Task { await tabMonitor.retryCurrentPage() } })
            VideoCompanionView(companion: tabMonitor.companion, tab: tabMonitor.registry.activeTab,
                               modelName: piBackend.currentDisplayModelName)
            transcriptScrollArea

            if let dialog = piBackend.displayedExtensionDialog {
                Divider()
                ExtensionUIDialogCard(request: dialog) { value, confirmed, cancelled in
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
                            Text(installed ? kind.displayName : "\(kind.displayName)（未安装）")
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
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.12), in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("切换 AI 后端（AGY、Pi 或其他已安装的 ACP 代理）")
            .disabled(!piBackend.mayChangeNativeConfiguration)

            Menu {
                if piBackend.availableModels.isEmpty {
                    Button(piBackend.connectionState == .ready ? "暂无可用模型" : "连接 \(piBackend.activeBackend.shortName) 并读取模型") {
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
                    Text(piBackend.currentDisplayModelName)
                        .safapiFont(.body, weight: .medium)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .safapiFont(.small)
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)
            .help("按供应商选择模型；勾选为当前运行连接的模型，生成期间保持不变")
            .disabled(!piBackend.mayChangeNativeConfiguration)

            if piBackend.availableThinkingLevels.count > 1 {
                Menu {
                    ForEach(piBackend.availableThinkingLevels, id: \.self) { level in
                        Button {
                            Task { await piBackend.selectThinkingLevel(level) }
                        } label: {
                            HStack {
                                Text("思考: \(level)")
                                if piBackend.sessionState?.thinkingLevel == level {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(piBackend.sessionState?.thinkingLevel ?? "off")
                        .safapiFont(.small)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("切换思考深度，生成期间保持不变")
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
                    .foregroundStyle(piBackend.connectionState == .stopped ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(piBackend.connectionState == .stopped ? "启动 \(piBackend.activeBackend.displayName) 后台进程" : "停止 \(piBackend.activeBackend.displayName) 后台进程")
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
        pendingPrompt?.project(piBackend.displayedTranscript, currentOrigin: piBackend.captureConversationOrigin()) ?? piBackend.displayedTranscript
    }

    private var transcriptScrollArea: some View {
        let transcript = presentedTranscript
        return ChatTranscriptView(
            payload: ChatTranscriptPayload(transcript: transcript,
                scopeKey: piBackend.displayedConversationScope + "/" + piBackend.conversationGeneration.uuidString,
                fontSize: fontSize, fontFamily: InterfaceFontFamily.from(raw: fontFamilyRaw),
                showProcessRecords: showProcessRecords, collapsed: collapsedEntryIds,
                emptyWarning: piBackend.detectedPiPath == nil ? "未检测到本地 \(piBackend.activeBackend.displayName) 命令，请先确认已安装并配置好认证，或在顶部切换其他后端。" : nil,
                cache: transcriptCache, page: historyPage),
            originals: transcript.entries,
            onLink: tabMonitor.openChatLink,
            onQuote: { entry in
                guard !piBackend.isSwitchingConversation else { return }
                onStageAttachment(.chatQuote(role: entry.role == .user ? "你" : "SafaPi", text: entry.plainText))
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
                    Button("查看原会话") {
                        tabMonitor.workspace.selectHistoricalConversation(piBackend.conversationScope, registry: tabMonitor.registry)
                    }.controlSize(.mini)
                    Button("停止原会话") { stopNativeRun() }
                        .controlSize(.mini).disabled(piBackend.isStoppingNativeConversation)
                        .help("仅停止原会话，不发送或清空当前草稿")
                }
            }
            if let activity = pendingPrompt?.stage.label ?? submissionStatus ?? piBackend.displayedTranscript.liveActivityLabel(isPreparingPrompt: isPreparingPrompt) {
                HStack(spacing: 7) {
                    if submissionStatus == nil { ProgressView().controlSize(.mini) }
                    Text(pendingPrompt == nil && submissionStatus == nil && piBackend.analysisPhase == "running" ? piBackend.analysisStatus : activity).safapiFont(.small).foregroundStyle(SafaPiTheme.muted).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 20)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("生成状态：" + activity)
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
                        Text(contextError.localizedDescription)
                            .safapiFont(.small)
                            .foregroundStyle(.secondary)
                        if contextError == .javascriptFromAppleEventsDisabled {
                            Button("改附当前页链接") {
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
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if !stagedAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(stagedAttachments) { item in
                            let summary = item.summary
                            HStack(spacing: 4) {
                                Image(systemName: iconName(for: summary.kind))
                                    .safapiFont(.small)
                                Text(summary.label)
                                    .safapiFont(.small)
                                    .lineLimit(1)
                                Button {
                                    stagedAttachments.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .safapiFont(.small)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }

            if !piBackend.displayedTranscript.isStreaming, !isPreparingPrompt, !piBackend.isSwitchingConversation {
                QuickActionSuggestionsBar(
                    companion: tabMonitor.companion,
                    activeTab: tabMonitor.registry.activeTab,
                    usedActionIDs: usedQuickActionIDs,
                    onSelect: triggerQuickAction
                )
            }

            VStack(spacing: 4) {
                ChatComposerField(text: $draft, placeholder: piBackend.displayedTranscript.isStreaming ? "输入追问…" : "输入问题…") { mode in
                    submitDraft(streamingBehavior: mode == .steer ? .steer : nil)
                }
                HStack(alignment: .center, spacing: 8) {
                    Menu {
                        Button("加入当前选中文字 (⌥⇧A)") { startSelectionCapture() }
                        Button("添加当前页引用") { startAttachmentCapture(body: true) }
                        Button("添加网页链接") { startAttachmentCapture(body: false) }
                        Button("浏览标签页", action: onOpenTabsPopover)
                    } label: {
                        Group {
                            if isCapturingContext { ProgressView().controlSize(.small) }
                            else { Image(systemName: "plus").font(.system(size: 15, weight: .medium)) }
                        }.frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("添加引用、网页链接或浏览标签页")
                    .disabled(piBackend.isSwitchingConversation || piBackend.isStoppingNativeConversation)
                    Spacer(minLength: 0)
                    if piBackend.displayedTranscript.isStreaming || isPreparingPrompt {
                        if !isPreparingPrompt && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button { submitDraft(streamingBehavior: .followUp) } label: {
                                Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 28)
                            }.buttonStyle(.plain).disabled(piBackend.isStoppingNativeConversation).help("排队追问")
                        }
                        Button {
                            cancelPendingSubmission(restoreDraft: true); tabMonitor.pauseOperations()
                            stopNativeRun()
                        } label: {
                            Image(systemName: "stop.fill").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SafaPiTheme.error).frame(width: 28, height: 28)
                                .background(SafaPiTheme.tint, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).disabled(piBackend.isStoppingNativeConversation).help("停止当前生成")
                    } else {
                        Button { submitDraft() } label: {
                            Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(canSend ? Color.white : SafaPiTheme.muted)
                                .frame(width: 28, height: 28)
                                .background(canSend ? SafaPiTheme.accent : SafaPiTheme.tint, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).disabled(!canSend).help("发送 (Enter)")
                    }
                }.padding(.horizontal, 6).padding(.bottom, 4)
            }
            .padding(5)
            .background(SafaPiTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(SafaPiTheme.line, lineWidth: 1))
        }
        .padding(10)
        .background(SafaPiTheme.paper)
    }

    private var canSend: Bool {
        !piBackend.isSwitchingConversation && !piBackend.isStoppingNativeConversation && !isPreparingPrompt && !isCapturingContext && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !stagedAttachments.isEmpty)
    }

    private func iconName(for kind: ChatAttachmentSummary.Kind) -> String {
        switch kind {
        case .tabLink: return "link"
        case .pageBody: return "doc.text"
        case .workspaceTabs: return "square.stack"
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
        guard !piBackend.isSwitchingConversation, !piBackend.isStoppingNativeConversation, !isPreparingPrompt, !isCapturingContext else { return }
        usedQuickActionIDs.insert(action.id)
        let extra = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let composed = extra.isEmpty ? action.prompt : "\(action.prompt)\n\n补充说明：\(extra)"
        submitDraft(overrideText: composed)
    }

    private func submitDraft(streamingBehavior: PiStreamingBehavior? = nil, overrideText: String? = nil) {
        let effectiveText = overrideText ?? draft
        let hasPayload = !effectiveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !stagedAttachments.isEmpty
        guard hasPayload, !isPreparingPrompt, !isCapturingContext, !piBackend.isSwitchingConversation, !piBackend.isStoppingNativeConversation else { return }
        historyPage = 0
        piBackend.cancelCompanionIntro()
        guard let origin = piBackend.captureConversationOrigin() else {
            submissionStatus = "聊天连接尚未就绪，请连接后重试。"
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
                        throw SafariContextError.executionFailed("当前 Safari 页面没有选中文字；你也可以在网页选中文字后右键选“服务 → 加入 SafaPi 对话”，或点网页里的“π 加入 SafaPi”。")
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
}

// MARK: - Extension dialogs

private struct ExtensionUIDialogCard: View {
    let request: PiExtensionUIRequest
    let onRespond: (_ value: String?, _ confirmed: Bool?, _ cancelled: Bool) -> Void

    @State private var inputText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = request.title, !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            if let msg = request.message, !msg.isEmpty {
                Text(msg)
                    .safapiFont()
                    .foregroundStyle(.secondary)
            }

            switch request.method {
            case "confirm":
                HStack(spacing: 8) {
                    Button("确认") { onRespond(nil, true, false) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("拒绝") { onRespond(nil, false, false) }
                        .controlSize(.small)
                    Button("取消") { onRespond(nil, nil, true) }
                        .controlSize(.small)
                }

            case "select":
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(request.options, id: \.self) { option in
                        Button(option) {
                            onRespond(option, nil, false)
                        }
                        .controlSize(.small)
                    }
                    Button("取消") { onRespond(nil, nil, true) }
                        .controlSize(.mini)
                        .foregroundStyle(.secondary)
                }

            default:
                TextField(request.placeholder ?? "请输入…", text: $inputText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onAppear {
                        if inputText.isEmpty, let prefill = request.prefill {
                            inputText = prefill
                        }
                    }
                HStack(spacing: 8) {
                    Button("提交") { onRespond(inputText, nil, false) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("取消") { onRespond(nil, nil, true) }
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
    let activeTab: TrackedTabInfo?
    let usedActionIDs: Set<String>
    let onSelect: (ChatQuickAction) -> Void

    private var actions: [ChatQuickAction] {
        let base: [ChatQuickAction]
        if !companion.aiSuggestedActions.isEmpty {
            base = companion.aiSuggestedActions
        } else if let tab = activeTab {
            base = PageIntentSuggestions.localSuggestions(
                url: tab.url,
                title: tab.title,
                pageKind: companion.snapshot["kind"] as? String ?? "web",
                hasVideo: companion.hasVideo,
                isLiveUpdating: companion.isLiveUpdatingPage
            )
        } else {
            base = []
        }
        return base.filter { !usedActionIDs.contains($0.id) }
    }

    var body: some View {
        if !actions.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(actions) { action in
                        Button {
                            onSelect(action)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: action.icon)
                                    .safapiFont(.small)
                                    .foregroundStyle(action.source == .ai ? SafaPiTheme.accent : .secondary)
                                Text(action.label)
                                    .safapiFont(.small, weight: .medium)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(action.source == .ai ? SafaPiTheme.accent.opacity(0.10) : SafaPiTheme.surface)
                            )
                            .overlay(
                                Capsule().stroke(action.source == .ai ? SafaPiTheme.accent.opacity(0.28) : SafaPiTheme.line, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(action.requiresClarification ? "先读取内容并向你确认意图，再动笔" : action.prompt)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }
}
