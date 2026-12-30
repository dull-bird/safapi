import SafariPiCore
import SwiftUI

struct ConversationHistoryView: View {
    @ObservedObject var archive: ConversationArchive
    @ObservedObject var workspace: TopicWorkspace
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    var onNewConversation: (() -> Void)? = nil
    let onClose: () -> Void

    @State private var filter: ConversationHistoryScopeFilter = .all
    @State private var query = ""
    @State private var pendingDeleteID: String?
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    private static let zhDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private static let enDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.unitsStyle = .short
        return formatter
    }()

    private func formatRelativeDate(_ date: Date) -> String {
        (lang == .en ? Self.enDateFormatter : Self.zhDateFormatter).localizedString(for: date, relativeTo: Date())
    }

    private var currentURL: String? { tabs.registry.activeTab?.url }
    private var currentIdentity: WebConversationIdentity? { currentURL.flatMap { WebConversationIdentity.identify($0) } }

    private var allCount: Int {
        _ = archive.revision
        return archive.listConversations(ephemeral: backend.archiveIsEphemeral).count
    }

    private var records: [ConversationRecord] {
        _ = archive.revision
        return archive.filteredConversations(
            ephemeral: backend.archiveIsEphemeral,
            filter: filter,
            activeScopeID: backend.displayedConversationScope,
            currentURL: currentURL,
            nativeTabGroup: workspace.activeNativeTabGroup,
            query: query
        )
    }

    private var currentContextLabel: String {
        workspace.activeNativeTabGroup != nil ? L10n.t("本标签页组", "This Group", lang) : L10n.t("当前网页", "This Page", lang)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("历史会话", "History", lang))
                    .safapiFont(.body, weight: .semibold)
                Text(L10n.t("\(allCount) 条", "\(allCount)", lang))
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    if let onNewConversation {
                        onNewConversation()
                    } else {
                        workspace.startNewConversation(registry: tabs.registry)
                    }
                    onClose()
                } label: {
                    Label(L10n.t("新对话", "New", lang), systemImage: "square.and.pencil")
                }
                .controlSize(.small)
            }

            if backend.archiveIsEphemeral {
                Text(L10n.t("当前为临时会话模式，仅本次运行有效，关闭后不写入本机历史。", "Ephemeral session active; chats are not saved to local history.", lang))
                    .safapiFont(.small)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L10n.t("搜索标题、内容或网站", "Search title, text, or site", lang), text: $query)
                    .textFieldStyle(.plain)
                    .safapiFont()
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))

            Picker(L10n.t("范围", "Scope", lang), selection: $filter) {
                Text(currentContextLabel).tag(ConversationHistoryScopeFilter.currentContext)
                if currentIdentity != nil {
                    Text(L10n.t("同网站", "Same Site", lang)).tag(ConversationHistoryScopeFilter.sameSite)
                }
                Text(L10n.t("全部", "All", lang)).tag(ConversationHistoryScopeFilter.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: currentIdentity?.siteHost) { _, host in
                if host == nil && filter == .sameSite {
                    filter = .all
                }
            }

            Divider()

            if records.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(emptyStateMessage)
                        .safapiFont()
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(records) { record in
                            row(for: record)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .frame(width: 360, height: 420)
        .safapiFont()
        .onAppear {
            archive.reconcileLegacyArchivesIfNeeded()
        }
    }

    private var emptyStateMessage: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.t("没有找到匹配的历史会话", "No matching conversations", lang)
        }
        switch filter {
        case .currentContext:
            return workspace.activeNativeTabGroup != nil
                ? L10n.t("这个标签页组暂时还没有已保存的历史会话", "No archived conversations for this Tab Group yet", lang)
                : L10n.t("当前网页暂时还没有已保存的历史会话，可切到“同网站”或“全部”查看", "No saved history for this page yet; check Same Site or All", lang)
        case .sameSite:
            return L10n.t("当前网站暂时还没有其他历史会话", "No archived conversations on this site", lang)
        case .all:
            return L10n.t("暂无历史会话，提问后会自动保存到本机", "No saved history yet", lang)
        }
    }

    @ViewBuilder
    private func row(for record: ConversationRecord) -> some View {
        let _ = archive.revision
        let isCurrent = record.id == backend.displayedConversationScope
        let isConfirmingDelete = pendingDeleteID == record.id
        let isBookmarked = archive.isBookmarked(record.id, ephemeral: backend.archiveIsEphemeral)
        let iconKind: SiteIconKind = {
            if let group = record.nativeTabGroup, !group.isEmpty {
                return .tabGroup
            }
            if (record.siteHost?.isEmpty == false) || (record.pageURL?.isEmpty == false) {
                return .web(host: record.siteHost, pageURL: record.pageURL, fallbackTitle: record.title)
            }
            return .standalone
        }()

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 7) {
                SiteIconBadge(
                    store: tabs.siteIcons,
                    kind: iconKind,
                    size: 18
                )
                .padding(.top, 1)

                Button {
                    workspace.selectHistoricalConversation(record.id, registry: tabs.registry)
                    onClose()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(localizedTitle(record.title))
                                .safapiFont(.body, weight: isCurrent ? .semibold : .medium)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if isCurrent {
                                Text(L10n.t("当前", "Current", lang))
                                    .safapiFont(.small)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(SafaPiTheme.accent.opacity(0.16), in: Capsule())
                                    .foregroundStyle(SafaPiTheme.accent)
                            }
                        }

                        if !record.preview.isEmpty && record.preview != record.title {
                            Text(record.preview)
                                .safapiFont(.small)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        HStack(spacing: 8) {
                            if let group = record.nativeTabGroup, !group.isEmpty {
                                Label(group, systemImage: "rectangle.stack")
                                    .safapiFont(.small)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            } else if let host = record.siteHost, !host.isEmpty {
                                Text(host)
                                    .safapiFont(.small)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Text(L10n.t("\(record.messageCount) 条消息", "\(record.messageCount) msgs", lang))
                                .safapiFont(.small)
                                .foregroundStyle(.secondary)
                            Text(formatRelativeDate(record.updatedAt))
                                .safapiFont(.small)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isConfirmingDelete {
                    HStack(spacing: 4) {
                        Button(L10n.t("确认删除", "Delete", lang), role: .destructive) {
                            pendingDeleteID = nil
                            deleteRecord(record)
                        }
                        .controlSize(.mini)
                        Button(L10n.t("取消", "Cancel", lang)) {
                            pendingDeleteID = nil
                        }
                        .controlSize(.mini)
                    }
                } else {
                    HStack(spacing: 4) {
                        Button {
                            archive.toggleBookmark(record.id, ephemeral: backend.archiveIsEphemeral)
                        } label: {
                            Image(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
                                .foregroundStyle(isBookmarked ? SafaPiTheme.accent : .secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(isBookmarked
                              ? L10n.t("取消置顶到顶部书签条", "Unpin from bookmark strip", lang)
                              : L10n.t("置顶到顶部书签条", "Pin to bookmark strip", lang))

                        if let url = record.pageURL, SafariBrowserPolicy.publicWebURL(url) != nil {
                            Button {
                                Task { @MainActor in
                                    await tabs.openOrFocusConversation(record: record)
                                }
                                onClose()
                            } label: {
                                Image(systemName: "safari")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(L10n.t("切到原网页并打开此对话", "Switch Safari to source page and open chat", lang))
                        }

                        Button {
                            pendingDeleteID = record.id
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.t("删除这条历史会话", "Delete conversation", lang))
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(isCurrent ? SafaPiTheme.accent.opacity(0.08) : Color.secondary.opacity(0.05))
        )
    }

    private func localizedTitle(_ title: String) -> String {
        guard lang == .en else { return title }
        if title == "历史对话" { return "Saved Chat" }
        if title == "独立对话" { return "Standalone Chat" }
        if title == "当前网页" { return "Current Page" }
        if title.hasPrefix("标签页组：") {
            return "Tab Group: " + title.dropFirst("标签页组：".count)
        }
        return title
    }

    private func deleteRecord(_ record: ConversationRecord) {
        if record.id == backend.displayedConversationScope || record.id == workspace.scopeID { tabs.pauseOperations() }
        Task {
            await HistoryDeletionCoordinator.delete(id: record.id, workspace: workspace, backend: backend, registry: { tabs.registry }) { next in
                tabs.pauseOperations()
                tabs.companion.setScope(next)
            }
        }
    }
}
