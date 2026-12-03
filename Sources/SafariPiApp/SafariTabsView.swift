import SafariPiCore
import SwiftUI

struct SafariTabsView: View {
    @ObservedObject var safariBridge: AppleEventsSafariBridge
    @ObservedObject var tabMonitor: SafariTabMonitor
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var piBackend: PiRpcClient
    let onAttachAndClose: (SafariContextAttachment) -> Void

    @State private var searchQuery: String = ""
    @State private var loadingTabId: String?
    @State private var pageExtractError: SafariContextError?
    @State private var captureNonce: UUID?

    private var displayedTabs: [TrackedTabInfo] {
        tabMonitor.registry.findTabs(query: searchQuery, limit: 80)
    }

    private var relatedIdsForActive: Set<String> {
        guard let activeId = tabMonitor.registry.activeTab?.id else { return [] }
        return Set(tabMonitor.registry.relatedTabs(for: activeId, limit: 10).map { $0.tab.id })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("搜索标签标题、域名、arXiv ID…", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                Button {
                    pageExtractError = nil
                    Task { await tabMonitor.refreshNow(force: true) }
                } label: {
                    if tabMonitor.isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .controlSize(.small)
                .disabled(tabMonitor.isRefreshing)
                .help("刷新 Safari 标签列表")
            }

            HStack {
                Text("\(tabMonitor.registry.tabs.count) 个已打开标签")
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
                Spacer()
                if !tabMonitor.registry.tabs.isEmpty {
                    Button("全部附入对话") {
                        if piBackend.captureConversationOrigin() != nil { onAttachAndClose(.workspaceTabs(tabMonitor.registry.tabs.map(\.asMetadata))) }
                    }
                    .controlSize(.mini)
                }
            }

            if let err = tabMonitor.lastError ?? pageExtractError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(err.localizedDescription)
                        .safapiFont()
                        .foregroundStyle(.red)
                    if err == .automationDenied {
                        Button("打开自动化设置") {
                            permissions.openAutomationSettings()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if displayedTabs.isEmpty {
                        Text(tabMonitor.registry.tabs.isEmpty ? "暂无可显示的 Safari 标签页。" : "未找到匹配的标签页。")
                            .safapiFont()
                            .foregroundStyle(.secondary)
                            .padding(.top, 12)
                    } else {
                        ForEach(displayedTabs) { tab in
                            tabRow(tab)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(12)
        .disabled(piBackend.isSwitchingConversation)
        .onChange(of: piBackend.conversationGeneration) { _, _ in captureNonce = nil; loadingTabId = nil; pageExtractError = nil }
        .onDisappear { captureNonce = nil; loadingTabId = nil }
        .onAppear {
            Task { await tabMonitor.refreshNow(force: false) }
        }
    }

    private func tabRow(_ tab: TrackedTabInfo) -> some View {
        let isActive = (tab.id == tabMonitor.registry.activeTab?.id)
        let isPrev = (tab.id == tabMonitor.registry.previousTab?.id)
        let isRelated = relatedIdsForActive.contains(tab.id)

        return HStack(spacing: 6) {
            Button {
                tabMonitor.focusTab(tabId: tab.id)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isActive ? Color.accentColor : (isRelated ? Color.green : Color.secondary.opacity(0.35)))
                        .frame(width: 6, height: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(tab.title)
                                .safapiFont()
                                .fontWeight(isActive ? .semibold : .regular)
                                .lineLimit(1)
                            if isRelated {
                                Text("关联")
                                    .safapiFont(.small)
                                    .padding(.horizontal, 4)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.green)
                            } else if isPrev {
                                Text("上一个")
                                    .safapiFont(.small)
                                    .padding(.horizontal, 4)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if !tab.url.isEmpty {
                            Text(tab.url)
                                .safapiFont(.small)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button("附链接") {
                if piBackend.captureConversationOrigin() != nil { onAttachAndClose(.tabMetadata(tab.asMetadata)) }
            }
            .controlSize(.mini)

            Button {
                guard let origin = piBackend.captureConversationOrigin() else { return }
                let nonce = UUID(); captureNonce = nonce; loadingTabId = tab.id; pageExtractError = nil
                Task { await attachTabPageContent(tab, origin: origin, nonce: nonce) }
            } label: {
                if loadingTabId == tab.id {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Text("读正文")
                }
            }
            .controlSize(.mini)
            .disabled(loadingTabId != nil)
        }
        .padding(.vertical, 2)
    }

    private func attachTabPageContent(_ tab: TrackedTabInfo, origin: ConversationOrigin, nonce: UUID) async {
        defer { if captureNonce == nonce { loadingTabId = nil; captureNonce = nil } }
        do {
            let attachment = try await ScopedAttachmentCapture.run(origin: origin, current: piBackend.captureConversationOrigin) {
                let content = try await safariBridge.fetchPageContent(windowId: tab.windowId, tabIndex: tab.tabIndex, expectedURL: tab.url)
                return .pageContent(content)
            }
            guard captureNonce == nonce, let attachment else { return }
            onAttachAndClose(attachment)
        } catch {
            guard captureNonce == nonce, piBackend.acceptsConversationOrigin(origin), !Task.isCancelled else { return }
            pageExtractError = (error as? SafariContextError) ?? .executionFailed(error.localizedDescription)
        }
    }
}
