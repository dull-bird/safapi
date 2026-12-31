import AppKit
import SafariPiCore
import SwiftUI

private struct BookmarkStripSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0 || next.height > 0 { value = next }
    }
}

private struct BookmarkChipFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct HoverCardWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

/// Calm single-row session bookmark strip:
/// - Leading Pin toggle locks the current conversation across tab switches.
/// - Bookmarked and recent conversations stay compact as uniform, visually restrained site icons
///   (active item stands out cleanly; inactive icons stay muted until hovered).
/// - Hovering any icon immediately reveals a floating title preview card without shifting layout.
struct SessionBookmarkStrip: View {
    @ObservedObject var archive: ConversationArchive
    @ObservedObject var workspace: TopicWorkspace
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    @ObservedObject var siteIcons: SiteIconStore

    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hoveredEntryID: String? = nil
    @State private var stripSize: CGSize = .zero
    @State private var chipFrames: [String: CGRect] = [:]
    @State private var hoverCardWidth: CGFloat = 0

    private static let recentStripLimit = 5
    private static let coordinateSpaceName = "safapiBookmarkStrip"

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
        let split = archive.stripConversations(ephemeral: ephemeral, recentLimit: Self.recentStripLimit)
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
                if recentEntries.count > Self.recentStripLimit {
                    recentEntries = Array(recentEntries.prefix(Self.recentStripLimit))
                }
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
        let allEntries = entries.bookmarked + entries.recent
        let linkedCount = workspace.linkedTabCount(in: tabs.registry)
        let hoveredEntry = hoveredEntryID.flatMap { id in allEntries.first(where: { $0.id == id }) }

        HStack(spacing: 5) {
            pinContextButton

            Rectangle()
                .fill(SafaPiTheme.line.opacity(0.55))
                .frame(width: 0.75, height: 13)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(entries.bookmarked) { entry in
                            bookmarkChip(entry: entry, isActive: entry.id == activeScopeID, linkedCount: linkedCount)
                                .id(entry.id)
                        }

                        if !entries.bookmarked.isEmpty && !entries.recent.isEmpty {
                            Rectangle()
                                .fill(SafaPiTheme.line.opacity(0.50))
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
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        proxy.scrollTo(next, anchor: .center)
                    }
                }
            }

            bookmarkCurrentButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(SafaPiTheme.paper)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: BookmarkStripSizeKey.self, value: geo.size)
            }
        )
        .coordinateSpace(name: Self.coordinateSpaceName)
        .onPreferenceChange(BookmarkStripSizeKey.self) { stripSize = $0 }
        .onPreferenceChange(BookmarkChipFramesKey.self) { chipFrames = $0 }
        .overlay(alignment: .topLeading) {
            if let hoveredEntry {
                floatingHoverPreview(for: hoveredEntry)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hoveredEntryID)
        .onDisappear {
            hoveredEntryID = nil
        }
    }

    @ViewBuilder
    private func floatingHoverPreview(for entry: StripEntry) -> some View {
        let isActive = entry.id == activeScopeID
        let maxCardWidth = max(140, min(268, stripSize.width - 16))
        let anchorMidX = chipFrames[entry.id]?.midX ?? (stripSize.width / 2)
        let effectiveWidth = hoverCardWidth > 0 ? min(hoverCardWidth, maxCardWidth) : min(maxCardWidth, 180)
        let clampedX = min(
            max(anchorMidX - effectiveWidth / 2, 8),
            max(8, stripSize.width - effectiveWidth - 8)
        )
        let subtitle = hoverSubtitle(for: entry, isActive: isActive)

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if entry.isBookmarked {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(SafaPiTheme.accent)
                }
                Text(localizedTitle(entry.title))
                    .safapiFont(.small, weight: .semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if !subtitle.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(subtitle.enumerated()), id: \.offset) { idx, part in
                        if idx > 0 {
                            Rectangle()
                                .fill(SafaPiTheme.line.opacity(0.65))
                                .frame(width: 0.75, height: 8)
                        }
                        Text(part)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SafaPiTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(SafaPiTheme.line.opacity(colorScheme == .dark ? 0.85 : 0.70), lineWidth: 0.75)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.14),
            radius: 10,
            x: 0,
            y: 4
        )
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: HoverCardWidthKey.self, value: geo.size.width)
            }
        )
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: maxCardWidth, alignment: .leading)
        .onPreferenceChange(HoverCardWidthKey.self) { hoverCardWidth = $0 }
        .offset(x: clampedX, y: max(26, stripSize.height) + 4)
        .animation(nil, value: clampedX)
        .allowsHitTesting(false)
    }

    private func hoverSubtitle(for entry: StripEntry, isActive: Bool) -> [String] {
        var parts: [String] = []
        if isActive {
            parts.append(L10n.t("当前对话", "Current", lang))
        }
        if let group = entry.nativeTabGroup, !group.isEmpty {
            parts.append(L10n.t("标签页组 \(group)", "Group \(group)", lang))
        } else if let host = entry.siteHost, !host.isEmpty {
            parts.append(host)
        }
        if entry.messageCount > 0 {
            parts.append(L10n.t("\(entry.messageCount) 条", "\(entry.messageCount) msgs", lang))
        }
        if let date = entry.updatedAt {
            let formatter = lang == .en ? Self.enDateFormatter : Self.zhDateFormatter
            parts.append(formatter.localizedString(for: date, relativeTo: Date()))
        }
        return parts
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
            linkedCount: isActive && linkedCount > 1 ? linkedCount : 0,
            isHovered: hoveredEntryID == entry.id,
            icon: {
                SiteIconBadge(
                    store: siteIcons,
                    kind: iconKind,
                    size: isActive ? 14 : 13,
                    overrideImage: liveOverrideImage,
                    overrideBackdrop: liveOverrideBackdrop,
                    activeTab: activeTab,
                    bridge: tabs.pageObservationBridge,
                    allowPageProbe: allowLiveProbe
                )
            },
            onHoverChange: { hovering in
                if hovering {
                    hoveredEntryID = entry.id
                } else if hoveredEntryID == entry.id {
                    hoveredEntryID = nil
                }
            },
            action: {
                hoveredEntryID = nil
                guard !isActive else { return }
                workspace.selectHistoricalConversation(entry.id, registry: tabs.registry)
            }
        )
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: BookmarkChipFramesKey.self,
                    value: [entry.id: geo.frame(in: .named(Self.coordinateSpaceName))]
                )
            }
        )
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
    let linkedCount: Int
    let isHovered: Bool
    @ViewBuilder let icon: () -> Icon
    let onHoverChange: (Bool) -> Void
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                HStack(spacing: 3) {
                    ZStack(alignment: .bottomTrailing) {
                        icon()
                            .saturation(isActive || isHovered ? 1.0 : 0.25)
                            .opacity(isActive ? 1.0 : (isHovered ? 0.98 : 0.65))
                        if isBookmarked && !isActive {
                            Circle()
                                .fill(SafaPiTheme.accent)
                                .frame(width: 4.5, height: 4.5)
                                .overlay(Circle().stroke(SafaPiTheme.paper, lineWidth: 0.8))
                                .offset(x: 2, y: 2)
                        }
                    }

                    if isActive && linkedCount > 1 {
                        Text("\(linkedCount)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(SafaPiTheme.accent)
                            .padding(.trailing, 1)
                    }
                }
                .padding(.horizontal, isActive && linkedCount > 1 ? 6 : 0)
                .frame(minWidth: 26, minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isActive ? SafaPiTheme.accent.opacity(0.14) : (isHovered ? SafaPiTheme.tint : Color.clear))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(
                            isActive
                                ? SafaPiTheme.accent.opacity(0.36)
                                : (isHovered ? SafaPiTheme.line.opacity(0.65) : Color.clear),
                            lineWidth: isActive ? 0.8 : 0.6
                        )
                )
                .overlay(alignment: .bottom) {
                    if isActive {
                        Capsule()
                            .fill(SafaPiTheme.accent)
                            .frame(width: 10, height: 1.75)
                            .offset(y: -0.5)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { onHoverChange($0) }
    }
}
