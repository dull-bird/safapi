import SafariPiCore
import SwiftUI

struct ReadingCompanionCard: View {
    @ObservedObject var companion: ReadingCompanion
    let tab: TrackedTabInfo?
    @ObservedObject var icon: WebsiteIconLoader
    let permitsIcon: @MainActor (TrackedTabInfo) -> Bool
    var siteIcons: SiteIconStore? = nil
    var bridge: (any ReadingObservationBridge)? = nil
    var showSiteIcon: Bool = true
    var onRetry: () -> Void = {}
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    private var url: String { tab?.url ?? "" }
    private var iconAllowed: Bool { tab.map(permitsIcon) ?? false }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 7) {
            if let tab, showSiteIcon {
              Group {
                if iconAllowed, icon.pageURL == tab.url, let image = icon.image {
                  switch icon.backdrop {
                  case .light:
                    ZStack {
                      Color.white
                      Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.5)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                  case .dark:
                    ZStack {
                      Color(white: 0.16)
                      Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(1.5)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                  case .none:
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                      .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Color.primary.opacity(0.10), lineWidth: 0.5))
                  }
                } else if let siteIcons {
                  SiteIconBadge(
                    store: siteIcons,
                    kind: .web(host: tab.host, pageURL: tab.url, fallbackTitle: tab.title),
                    size: 16,
                    activeTab: tab,
                    bridge: bridge,
                    allowPageProbe: iconAllowed
                  )
                } else { Image(systemName: "globe").foregroundStyle(.secondary) }
              }
              .frame(width: 16, height: 16).clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous)).accessibilityHidden(true)
            } else if tab != nil {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6.5, height: 6.5)
                    .accessibilityHidden(true)
            } else if companion.preparingCurrentDocument || (companion.waitingForPage && companion.preparationFollowupDelay != nil) {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "doc.text").foregroundStyle(SafaPiTheme.accent)
            }
            Text(companion.friendlyStatus(url: url)).foregroundStyle(.secondary).lineLimit(2)
            if let tab, !tab.host.isEmpty {
                Text(tab.host)
                    .safapiFont(.small)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if companion.preparingCurrentDocument || (companion.waitingForPage && companion.preparationFollowupDelay != nil) {
                ProgressView().controlSize(.mini)
            }
            if companion.readingFailure != nil || (companion.waitingForPage && companion.preparationFollowupDelay == nil) || companion.safetyPauseReason != nil || companion.isLiveUpdatingPage || companion.proactiveFailed {
                Button(L10n.t("重新读取", "Retry", lang), action: onRetry).controlSize(.small)
            }
          }
          .help(tab?.title ?? url)
          .accessibilityLabel(L10n.t("当前网页：", "Current page: ", lang) + String((tab?.title ?? url).prefix(160)))
          if !companion.proactiveStatus.isEmpty {
            Text(companion.proactiveStatus)
              .safapiFont(.small)
              .foregroundStyle(companion.proactiveStatus.hasPrefix("✨") ? SafaPiTheme.accent : .secondary)
              .lineLimit(2)
          }
        }
        .safapiFont().padding(.horizontal, 10).padding(.vertical, showSiteIcon ? 7 : 5)
        .task(id: [tab?.id ?? "", url, iconAllowed ? "allowed" : "off"]) {
            let current = tab
            await icon.load(current, allowed: iconAllowed, mayContinue: { current.map(permitsIcon) ?? false })
        }
    }

    private var statusDotColor: Color {
        if companion.readingFailure != nil || companion.safetyPauseReason != nil || companion.proactiveFailed {
            return .orange.opacity(0.85)
        }
        if companion.preparingCurrentDocument || (companion.waitingForPage && companion.preparationFollowupDelay != nil) {
            return SafaPiTheme.accent.opacity(0.85)
        }
        if companion.waitingForPage {
            return .secondary.opacity(0.45)
        }
        return .green.opacity(0.75)
    }
}

struct CompanionPrivacySettings: View {
    @ObservedObject var companion: ReadingCompanion
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        GroupBox(L10n.t("阅读与伴读", "Reading & Companion", lang)) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L10n.t("自动读取当前网页", "Auto-read active webpage", lang), isOn: $companion.globalObservation)
                Toggle(L10n.t("打开网页自动生成摘要", "Auto-summarize opened pages", lang), isOn: $companion.proactiveEnabled)
                    .onChange(of: companion.proactiveEnabled) { _, enabled in if enabled { companion.globalObservation = true } }
                Toggle(L10n.t("网页重点高亮与提示", "Read-only key-point highlights", lang), isOn: $companion.pageHighlightsEnabled)
                Toggle(L10n.t("视频本地 AI 弹幕", "Local video AI danmaku", lang), isOn: $companion.videoDanmakuEnabled)
                DisclosureGroup(L10n.t("更多阅读与记忆设置", "More Reading & Memory Settings", lang)) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(L10n.t("暂停自动读取", "Pause automatic reading", lang), isOn: $companion.paused)
                        Toggle(L10n.t("视频到点提醒", "Timed video hints", lang), isOn: $companion.videoTimelineEnabled)
                        Toggle(L10n.t("保存阅读与讨论记忆", "Save reading & discussion memory", lang), isOn: $companion.remembers)
                        LearningSettingsView(companion: companion)
                        DisclosureGroup(L10n.t("范围与数据", "Sites & Stored Data", lang)) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(L10n.t(
                                    "站点读取范围会记住。敏感页面与忽略的网站不读取；Safari 无痕窗口需手动暂停。网页重点高亮与视频弹幕仅在本机前端渲染覆盖层，不改动原页数据，也不向任何视频网站发送真实弹幕；关闭或切页立即清除。",
                                    "Sensitive pages and excluded sites are never read automatically. Highlights and danmaku are strictly local read-only overlays and clear when leaving the page.",
                                    lang
                                )).safapiFont(.small).foregroundStyle(.secondary)
                                Text(L10n.t(
                                    "当前页变化后更新，保留最近的修订片段。长期记忆保留最多30天、150条，以本机明文保存；关闭不删除旧记录。",
                                    "Long-term memory stores up to 150 entries / 30 days locally; disabling keeps old records until cleared.",
                                    lang
                                )).safapiFont(.small).foregroundStyle(.secondary)
                                ForEach(companion.excludedHosts, id: \.self) { host in
                                    HStack { Text(L10n.t("忽略的网站：\(host)", "Excluded: \(host)", lang)).lineLimit(1); Spacer(); Button(L10n.t("恢复", "Allow", lang)) { companion.excludedHosts.removeAll { $0 == host } }.controlSize(.mini) }
                                }
                                ForEach(companion.allowedHosts, id: \.self) { host in
                                    HStack { Text(host).lineLimit(1); Spacer(); Button(L10n.t("移除", "Remove", lang)) { companion.removeSite(host) }.controlSize(.mini) }
                                }
                                Button(L10n.t("清除阅读记忆", "Clear Reading Memory", lang)) { companion.forgetMemory() }.controlSize(.small)
                                Text(L10n.t("聊天会话单独保存。临时会话不写入聊天档案。", "Chat sessions are stored separately; ephemeral sessions are not persisted.", lang)).safapiFont(.small).foregroundStyle(.secondary)
                            }.padding(.top, 5)
                        }
                    }.padding(.top, 6)
                }
            }.safapiFont().padding(.top, 4)
        }
    }
}
