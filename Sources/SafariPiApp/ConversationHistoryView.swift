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

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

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
        workspace.activeNativeTabGroup != nil ? "本标签页组" : "当前网页"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("历史会话")
                    .safapiFont(.body, weight: .semibold)
                Text("\(allCount) 条")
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
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .controlSize(.small)
            }

            if backend.archiveIsEphemeral {
                Text("当前为临时会话模式，仅本次运行有效，关闭后不写入本机历史。")
                    .safapiFont(.small)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索标题、内容或网站", text: $query)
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

            Picker("范围", selection: $filter) {
                Text(currentContextLabel).tag(ConversationHistoryScopeFilter.currentContext)
                if currentIdentity != nil {
                    Text("同网站").tag(ConversationHistoryScopeFilter.sameSite)
                }
                Text("全部").tag(ConversationHistoryScopeFilter.all)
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
            return "没有找到匹配的历史会话"
        }
        switch filter {
        case .currentContext:
            return workspace.activeNativeTabGroup != nil
                ? "这个标签页组暂时还没有已保存的历史会话"
                : "当前网页暂时还没有已保存的历史会话，可切到“同网站”或“全部”查看"
        case .sameSite:
            return "当前网站暂时还没有其他历史会话"
        case .all:
            return "暂无历史会话，提问后会自动保存到本机"
        }
    }

    @ViewBuilder
    private func row(for record: ConversationRecord) -> some View {
        let isCurrent = record.id == backend.displayedConversationScope
        let isConfirmingDelete = pendingDeleteID == record.id

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Button {
                    workspace.selectHistoricalConversation(record.id, registry: tabs.registry)
                    onClose()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(record.title)
                                .safapiFont(.body, weight: isCurrent ? .semibold : .medium)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if isCurrent {
                                Text("当前")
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
                            Text("\(record.messageCount) 条消息")
                                .safapiFont(.small)
                                .foregroundStyle(.secondary)
                            Text(Self.relativeDateFormatter.localizedString(for: record.updatedAt, relativeTo: Date()))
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
                        Button("确认删除", role: .destructive) {
                            pendingDeleteID = nil
                            deleteRecord(record)
                        }
                        .controlSize(.mini)
                        Button("取消") {
                            pendingDeleteID = nil
                        }
                        .controlSize(.mini)
                    }
                } else {
                    Button {
                        pendingDeleteID = record.id
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除这条历史会话")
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
