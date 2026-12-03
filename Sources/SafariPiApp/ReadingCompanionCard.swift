import SafariPiCore
import SwiftUI

struct ReadingCompanionCard: View {
    @ObservedObject var companion: ReadingCompanion
    let tab: TrackedTabInfo?
    @ObservedObject var icon: WebsiteIconLoader
    let permitsIcon: @MainActor (TrackedTabInfo) -> Bool
    var onRetry: () -> Void = {}
    private var url: String { tab?.url ?? "" }
    private var iconAllowed: Bool { tab.map(permitsIcon) ?? false }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
          HStack(spacing: 7) {
            if companion.preparingCurrentDocument || (companion.waitingForPage && companion.preparationFollowupDelay != nil) {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "doc.text").foregroundStyle(SafaPiTheme.accent)
            }
            Text(companion.friendlyStatus(url: url)).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            if companion.readingFailure != nil || (companion.waitingForPage && companion.preparationFollowupDelay == nil) || companion.safetyPauseReason != nil || companion.isLiveUpdatingPage {
                Button("重新读取", action: onRetry).controlSize(.mini)
            }
          }
          if !companion.proactiveStatus.isEmpty {
            Text(companion.proactiveStatus).safapiFont(.small).foregroundStyle(.secondary).lineLimit(2)
          }
          if let tab {
            HStack(spacing: 6) {
              Group {
                if iconAllowed, icon.pageURL == tab.url, let image = icon.image {
                  Image(nsImage: image).resizable().scaledToFit()
                } else { Image(systemName: "globe").foregroundStyle(.secondary) }
              }
              .frame(width: 16, height: 16).clipShape(RoundedRectangle(cornerRadius: 3)).accessibilityHidden(true)
              Text(String((tab.title.isEmpty ? tab.host : tab.title).prefix(160)))
                .lineLimit(1).truncationMode(.tail).help(tab.host)
                .accessibilityLabel("当前网页：" + String(tab.title.prefix(160)))
              Spacer(minLength: 0)
            }
          }
        }
        .safapiFont().padding(.horizontal, 10).padding(.vertical, 7)
        .task(id: [tab?.id ?? "", url, iconAllowed ? "allowed" : "off"]) {
            let current = tab
            await icon.load(current, allowed: iconAllowed, mayContinue: { current.map(permitsIcon) ?? false })
        }
    }
}

struct CompanionPrivacySettings: View {
    @ObservedObject var companion: ReadingCompanion
    var body: some View {
        GroupBox("页面读取与记忆") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("自动读取当前网页", isOn: $companion.globalObservation)
                Toggle("网页重点高亮与提示", isOn: $companion.pageHighlightsEnabled)
                Toggle("暂停自动读取", isOn: $companion.paused)
                Toggle("视频到点提醒", isOn: $companion.videoTimelineEnabled)
                Toggle("视频本地 AI 弹幕", isOn: $companion.videoDanmakuEnabled)
                Toggle("保存阅读与讨论记忆", isOn: $companion.remembers)
                LearningSettingsView(companion: companion)
                DisclosureGroup("范围与数据") {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("站点读取范围会记住。敏感页面与忽略的网站不读取；Safari 无痕窗口需手动暂停。网页重点高亮与视频弹幕仅在本机前端渲染覆盖层，不改动原页数据，也不向任何视频网站发送真实弹幕；关闭或切页立即清除。").safapiFont(.small).foregroundStyle(.secondary)
                        Text("当前页变化后更新，保留最近的修订片段。长期记忆保留最多30天、150条，以本机明文保存；关闭不删除旧记录。").safapiFont(.small).foregroundStyle(.secondary)
                        ForEach(companion.excludedHosts, id: \.self) { host in
                            HStack { Text("忽略的网站：\(host)").lineLimit(1); Spacer(); Button("恢复") { companion.excludedHosts.removeAll { $0 == host } }.controlSize(.mini) }
                        }
                        ForEach(companion.allowedHosts, id: \.self) { host in
                            HStack { Text(host).lineLimit(1); Spacer(); Button("移除") { companion.removeSite(host) }.controlSize(.mini) }
                        }
                        Button("清除阅读记忆") { companion.forgetMemory() }.controlSize(.small)
                        Text("聊天会话单独保存。临时会话不写入聊天档案。").safapiFont(.small).foregroundStyle(.secondary)
                    }.padding(.top, 5)
                }
            }.safapiFont().padding(.top, 4)
        }
    }
}
