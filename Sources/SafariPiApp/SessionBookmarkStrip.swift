import AppKit
import SafariPiCore
import SwiftUI

/// Lightweight single-row session bookmark strip:
/// - Leading Pin toggle locks the current conversation across tab switches.
/// - Active conversation expands gently to show website favicon + short title.
/// - Bookmarked and recent conversations stay compact as scannable site favicons
///   (hover reveals full title/site/time; single click switches sidebar chat without yanking Safari).
struct SessionBookmarkStrip: View {
    @ObservedObject var archive: ConversationArchive
    @ObservedObject var workspace: TopicWorkspace
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    @ObservedObject var siteIcons: SiteIconStore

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

    private var ephemeral: Bool { backend.archiveIsEphemeral }
    private var activeScopeID: String { backend.displayedConversationScope }

    private struct StripEntry: Identifiable, Equatable {
        let id: String
        let title: String
        let siteHost: String?
        let pageURL: String?
        let nativeTabGroup: String?
        let messageCount: Int
        let updatedAt: Date?
        let isBookmarked: Bool
        let isLiveUnsavedCurrent: Bool
        let record: ConversationRecord?
    }

    private func buildEntries() -> (bookmarked: [StripEntry], recent: [StripEntry]) {
        _ = archive.revision
        let split = archive.stripConversations(ephemeral: ephemeral, recentLimit: 10)
        var bookmarkedEntries = split.bookmarked.map { rec in
            StripEntry(
                id: rec.id,
                title: rec.title,
                siteHost: rec.siteHost,
                pageURL: rec.pageURL,
                nativeTabGroup: rec.nativeTabGroup,
                messageCount: rec.messageCount,
                updatedAt: rec.updatedAt,
                isBookmarked: true,
                isLiveUnsavedCurrent: false,
                record: rec
            )
        }
        var recentEntries = split.recent.map { rec in
            StripEntry(
                id: rec.id,
                title: rec.title,
                siteHost: rec.siteHost,
                pageURL: rec.pageURL,
                nativeTabGroup: rec.nativeTabGroup,
                messageCount: rec.messageCount,
                updatedAt: rec.updatedAt,
                isBookmarked: false,
                isLiveUnsavedCurrent: false,
                record: rec
            )
        }

        let alreadyIncluded = bookmarkedEntries.contains(where: { $0.id == activeScopeID })
            || recentEntries.contains(where: { $0.id == activeScopeID })
        if !alreadyIncluded {
            let activeTab = tabs.registry.activeTab
            let rec = archive.record(for: activeScopeID, ephemeral: ephemeral)
            let isPinnedBookmark = archive.isBookmarked(activeScopeID, ephemeral: ephemeral)
            let currentTitle = rec?.title
                ?? (workspace.activeNativeTabGroup.map { L10n.t("标签页组：\($0)", "Tab Group: \($0)", lang) })
                ?? activeTab.flatMap { tab in
                    let t = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    return t.isEmpty ? (tab.host.isEmpty ? nil : tab.host) : t
                }
                ?? workspace.title
            let currentHost = rec?.siteHost ?? activeTab?.host
            let currentURL = rec?.pageURL ?? activeTab?.url
            let currentEntry = StripEntry(
                id: activeScopeID,
                title: currentTitle,
                siteHost: currentHost,
                pageURL: currentURL,
                nativeTabGroup: rec?.nativeTabGroup ?? workspace.activeNativeTabGroup,
                messageCount: rec?.messageCount ?? 0,
                updatedAt: rec?.updatedAt,
                isBookmarked: isPinnedBookmark,
                isLiveUnsavedCurrent: rec == nil,
                record: rec
            )
            if isPinnedBookmark {
                bookmarkedEntries.append(currentEntry)
            } else {
                recentEntries.insert(currentEntry, at: 0)
            }
        }
        return (bookmarkedEntries, recentEntries)
    }

    private var canBookmarkCurrent: Bool {
        _ = archive.revision
        if archive.isBookmarked(activeScopeID, ephemeral: ephemeral) { return true }
        return archive.record(for: activeScopeID, ephemeral: ephemeral) != nil
            || ConversationArchive.hasSubstantiveMessages(backend.displayedTranscript)
    }

    private var isCurrentBookmarked: Bool {
        _ = archive.revision
        return archive.isBookmarked(activeScopeID, ephemeral: ephemeral)
    }

    var body: some View {
        let entries = buildEntries()
        let linkedCount = workspace.linkedTabCount(in: tabs.registry)

        HStack(spacing: 5) {
            pinContextButton

            Rectangle()
                .fill(SafaPiTheme.line.opacity(0.6))
                .frame(width: 0.75, height: 13)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(entries.bookmarked) { entry in
                            bookmarkChip(entry: entry, isActive: entry.id == activeScopeID, linkedCount: linkedCount)
                                .id(entry.id)
                        }

                        if !entries.bookmarked.isEmpty && !entries.recent.isEmpty {
                            Rectangle()
                                .fill(SafaPiTheme.line.opacity(0.55))
                                .frame(width: 0.75, height: 12)
                                .padding(.horizontal, 1)
                        }

                        ForEach(entries.recent) { entry in
                            bookmarkChip(entry: entry, isActive: entry.id == activeScopeID, linkedCount: linkedCount)
                                .id(entry.id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onChange(of: activeScopeID) { _, next in
                    withAnimation(.easeOut(duration: 0.16)) {
                        proxy.scrollTo(next, anchor: .center)
                    }
                }
            }

            bookmarkCurrentButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(SafaPiTheme.paper)
    }

    private var pinContextButton: some View {
        let pinned = workspace.isContextPinned
        return Button {
            workspace.toggleContextPin(registry: tabs.registry)
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 10.5, weight: pinned ? .semibold : .medium))
                .foregroundStyle(pinned ? SafaPiTheme.accent : .secondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(pinned ? SafaPiTheme.accent.opacity(0.14) : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(pinned ? SafaPiTheme.accent.opacity(0.32) : Color.clear, lineWidth: 0.75)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(SafaPiInteractiveButtonStyle())
        .help(pinned
              ? L10n.t("已固定当前对话，切换 Safari 标签页不会带走上下文；点击恢复自动跟随", "Chat pinned across tab switches; click to resume auto-following tabs", lang)
              : L10n.t("固定当前对话，切换 Safari 标签页时保持同一上下文", "Pin this chat so switching Safari tabs keeps the same context", lang))
        .accessibilityLabel(pinned
                            ? L10n.t("取消固定当前对话", "Unpin current chat", lang)
                            : L10n.t("固定当前对话", "Pin current chat", lang))
    }

    private var bookmarkCurrentButton: some View {
        let saved = isCurrentBookmarked
        return Button {
            archive.toggleBookmark(activeScopeID, ephemeral: ephemeral)
        } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .font(.system(size: 10.5, weight: saved ? .semibold : .medium))
                .foregroundStyle(saved ? SafaPiTheme.accent : .secondary)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(saved ? SafaPiTheme.accent.opacity(0.12) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(SafaPiInteractiveButtonStyle())
        .disabled(!canBookmarkCurrent)
        .opacity(canBookmarkCurrent ? 1.0 : 0.42)
        .help(saved
              ? L10n.t("取消置顶此会话书签", "Remove chat from pinned bookmarks", lang)
              : (canBookmarkCurrent
                 ? L10n.t("将当前会话加入轻量书签栏", "Pin current chat to bookmark strip", lang)
                 : L10n.t("发一条消息后即可收藏此会话为书签", "Send a message to bookmark this chat", lang)))
        .accessibilityLabel(saved
                            ? L10n.t("取消收藏书签", "Remove bookmark", lang)
                            : L10n.t("收藏当前会话为书签", "Bookmark current chat", lang))
    }

    @ViewBuilder
    private func bookmarkChip(entry: StripEntry, isActive: Bool, linkedCount: Int) -> some View {
        let matchesActiveLiveTab = !workspace.isViewingHistoricalOverride
            && isActive
            && tabs.registry.activeTab != nil
            && (entry.nativeTabGroup == nil)
        let activeTab = matchesActiveLiveTab ? tabs.registry.activeTab : nil
        let allowLiveProbe = activeTab.map(tabs.permitsWebsiteIcon) ?? false
        let liveOverrideImage: NSImage? = (allowLiveProbe && tabs.websiteIcon.pageURL == activeTab?.url) ? tabs.websiteIcon.image : nil
        let liveOverrideBackdrop: WebsiteIconBackdrop = liveOverrideImage != nil ? tabs.websiteIcon.backdrop : .none

        let iconKind: SiteIconKind = {
            if let group = entry.nativeTabGroup, !group.isEmpty {
                return .tabGroup
            }
            if (entry.siteHost?.isEmpty == false) || (entry.pageURL?.isEmpty == false) {
                return .web(host: entry.siteHost, pageURL: entry.pageURL, fallbackTitle: entry.title)
            }
            return .standalone
        }()

        SessionBookmarkPill(
            isActive: isActive,
            isBookmarked: entry.isBookmarked,
            shortLabel: shortChipLabel(for: entry),
            linkedCount: isActive && linkedCount > 1 ? linkedCount : 0,
            icon: {
                SiteIconBadge(
                    store: siteIcons,
                    kind: iconKind,
                    size: 14,
                    overrideImage: liveOverrideImage,
                    overrideBackdrop: liveOverrideBackdrop,
                    activeTab: activeTab,
                    bridge: tabs.pageObservationBridge,
                    allowPageProbe: allowLiveProbe
                )
            },
            action: {
                guard !isActive else { return }
                workspace.selectHistoricalConversation(entry.id, registry: tabs.registry)
            }
        )
        .help(tooltipText(for: entry, isActive: isActive))
        .accessibilityLabel(accessibilityText(for: entry, isActive: isActive))
        .contextMenu {
            if !entry.isLiveUnsavedCurrent || entry.isBookmarked {
                Button {
                    archive.toggleBookmark(entry.id, ephemeral: ephemeral)
                } label: {
                    Label(
                        entry.isBookmarked
                            ? L10n.t("取消置顶书签", "Unpin Bookmark", lang)
                            : L10n.t("置顶到书签", "Pin as Bookmark", lang),
                        systemImage: entry.isBookmarked ? "bookmark.slash" : "bookmark"
                    )
                }
            }

            if tabs.registry.activeTab != nil && workspace.activeNativeTabGroup == nil {
                if !isActive || workspace.isViewingHistoricalOverride {
                    Button {
                        workspace.joinCurrentTab(to: entry.id, registry: tabs.registry)
                    } label: {
                        Label(L10n.t("把当前网页并入此对话", "Include Current Page in This Chat", lang), systemImage: "link.badge.plus")
                    }
                }
            }

            if let record = entry.record, let url = record.pageURL, SafariBrowserPolicy.publicWebURL(url) != nil {
                Button {
                    Task { @MainActor in
                        await tabs.openOrFocusConversation(record: record)
                    }
                } label: {
                    Label(L10n.t("在 Safari 中切到原网页", "Switch Safari to Source Page", lang), systemImage: "safari")
                }
            }

            if let record = entry.record {
                Divider()
                Button(role: .destructive) {
                    if record.id == backend.displayedConversationScope || record.id == workspace.scopeID {
                        tabs.pauseOperations()
                    }
                    Task {
                        await HistoryDeletionCoordinator.delete(
                            id: record.id,
                            workspace: workspace,
                            backend: backend,
                            registry: { tabs.registry }
                        ) { next in
                            tabs.pauseOperations()
                            tabs.companion.setScope(next)
                        }
                    }
                } label: {
                    Label(L10n.t("删除此会话", "Delete Conversation", lang), systemImage: "trash")
                }
            }
        }
    }

    private func shortChipLabel(for entry: StripEntry) -> String {
        if let group = entry.nativeTabGroup, !group.isEmpty {
            return String(group.prefix(12))
        }
        if let host = entry.siteHost, !host.isEmpty {
            return compactSiteLabel(host)
        }
        if let url = entry.pageURL, let host = WebsiteIconPolicy.normalizedSiteHost(from: url) {
            return compactSiteLabel(host)
        }
        let cleanTitle = localizedTitle(entry.title).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanTitle.isEmpty ? L10n.t("对话", "Chat", lang) : String(cleanTitle.prefix(12))
    }

    private func compactSiteLabel(_ rawHost: String) -> String {
        let normalized = WebsiteIconPolicy.normalizedSiteHost(from: rawHost) ?? rawHost.lowercased()
        let parts = normalized.split(separator: ".").map(String.init)
        if parts.count >= 2 {
            let candidate = parts[0]
            if candidate.count >= 2 && candidate.count <= 14 {
                return candidate
            }
        }
        return String(normalized.prefix(14))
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

    private func tooltipText(for entry: StripEntry, isActive: Bool) -> String {
        var lines: [String] = [localizedTitle(entry.title)]
        var meta: [String] = []
        if let group = entry.nativeTabGroup, !group.isEmpty {
            meta.append(L10n.t("标签页组 \(group)", "Tab Group \(group)", lang))
        } else if let host = entry.siteHost, !host.isEmpty {
            meta.append(host)
        }
        if entry.messageCount > 0 {
            meta.append(L10n.t("\(entry.messageCount) 条消息", "\(entry.messageCount) msgs", lang))
        }
        if let date = entry.updatedAt {
            let formatter = lang == .en ? Self.enDateFormatter : Self.zhDateFormatter
            meta.append(formatter.localizedString(for: date, relativeTo: Date()))
        }
        if !meta.isEmpty {
            lines.append(meta.joined(separator: "  "))
        }
        if !isActive {
            lines.append(L10n.t("轻点查看对话，右键可并入当前页或切回原网页", "Click to switch chat; right-click to include current page or open source tab", lang))
        }
        return lines.joined(separator: "\n")
    }

    private func accessibilityText(for entry: StripEntry, isActive: Bool) -> String {
        let base = localizedTitle(entry.title)
        if isActive {
            return L10n.t("当前会话：\(base)", "Current chat: \(base)", lang)
        }
        if entry.isBookmarked {
            return L10n.t("书签会话：\(base)", "Bookmarked chat: \(base)", lang)
        }
        return L10n.t("最近会话：\(base)", "Recent chat: \(base)", lang)
    }
}

private struct SessionBookmarkPill<Icon: View>: View {
    let isActive: Bool
    let isBookmarked: Bool
    let shortLabel: String
    let linkedCount: Int
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            if isActive {
                HStack(spacing: 4) {
                    icon()
                    Text(shortLabel)
                        .safapiFont(.small, weight: .medium)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 108, alignment: .leading)
                    if linkedCount > 1 {
                        Text("\(linkedCount)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(SafaPiTheme.accent)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background(SafaPiTheme.accent.opacity(0.14), in: Capsule())
                    }
                    if isBookmarked {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(SafaPiTheme.accent.opacity(0.85))
                    }
                }
                .padding(.horizontal, 6.5)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(SafaPiTheme.accent.opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(SafaPiTheme.accent.opacity(0.32), lineWidth: 0.75)
                )
            } else {
                ZStack(alignment: .bottomTrailing) {
                    icon()
                        .opacity(isHovered ? 1.0 : 0.86)
                    if isBookmarked {
                        Circle()
                            .fill(SafaPiTheme.accent)
                            .frame(width: 4.5, height: 4.5)
                            .overlay(Circle().stroke(SafaPiTheme.paper, lineWidth: 0.8))
                            .offset(x: 2, y: 2)
                    }
                }
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? SafaPiTheme.tint : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isHovered ? SafaPiTheme.line.opacity(0.65) : Color.clear, lineWidth: 0.6)
                )
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(!reduceMotion && isHovered && !isActive ? 1.04 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
    }
}
