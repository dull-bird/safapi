import SwiftUI
import SafariPiCore

struct LearningSettingsView: View {
    @ObservedObject var companion: ReadingCompanion
    @State private var goals = ""
    @State private var interests = ""
    @State private var editing: CompanionMemoryEntry?
    @State private var memoryExpanded = false
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.t("视频 AI 提前准备", "Precompute Video Companion", lang), isOn: $companion.videoAIEnabled)
            Text(L10n.t(
                "默认仅在支持的视频详情页实际播放后准备；首页、推荐流与预览不启用。使用 " + ReadingCompanion.videoPreparationModel(for: lang) + "；少量视频字幕证据会发送给此模型，到点不调用模型。可关闭，暂停与忽略网站始终优先。",
                "Enabled only after real playback starts on supported video pages (never on feeds or previews). Uses " + ReadingCompanion.videoPreparationModel(for: lang) + " with bounded subtitle evidence; pausing or excluded sites override.",
                lang
            ))
                .safapiFont(.small).foregroundStyle(.secondary)
            if !companion.proactiveStatus.isEmpty { Text(companion.proactiveStatus).safapiFont(.small).foregroundStyle(.secondary) }
            DisclosureGroup(L10n.t("自动摘要说明", "Auto-Summary Behavior", lang)) {
                Text(L10n.t(
                    "每个网页只自动生成一次，不设每小时或24小时次数限制；内容过长会自动截断后再读取。准备期间若页面更新，会自动按最新内容最多重新读取2次。换页、切换会话或停止会取消。视频时间提示提前准备，播放到点不调用模型。",
                    "Generates at most once per page URL with bounded text truncation and up to 2 automatic refreshes if content updates mid-preparation. Switching tabs, scopes, or stopping cancels.",
                    lang
                ))
                    .safapiFont(.small).foregroundStyle(.secondary)
            }
            DisclosureGroup(L10n.t("背景偏好（可选）", "Reading Profile (Optional)", lang)) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("这些信息由你编辑，会作为各会话的参考背景。每项最多2000字，模型每次使用至多1000字。", "Optional background context edited by you (up to 2,000 chars each; 1,000 sent per session).", lang))
                        .safapiFont(.small).foregroundStyle(.secondary)
                    Text(L10n.t("当前目标", "Current Goals", lang))
                    TextEditor(text: $goals).frame(height: 65).border(.quaternary)
                    Text(L10n.t("关注领域", "Areas of Interest", lang))
                    TextEditor(text: $interests).frame(height: 65).border(.quaternary)
                    HStack {
                        Button(L10n.t("保存资料", "Save Profile", lang)) { companion.saveLearningProfile(goals: goals, interests: interests) }
                            .disabled(goals.count > 2000 || interests.count > 2000)
                        Button(L10n.t("清空资料", "Clear Profile", lang), role: .destructive) { companion.clearLearningProfile(); goals = companion.learningProfile.goals; interests = companion.learningProfile.interests }
                    }
                    Text(L10n.t("清空会影响之后的资料使用，已发送的内容和独立保存的对话不会一并删除。", "Clearing applies to future requests only; saved chats remain untouched.", lang))
                        .safapiFont(.small).foregroundStyle(.secondary)
                }
            }
            DisclosureGroup(L10n.t("查看和编辑阅读记忆", "View & Edit Reading Memory", lang), isExpanded: $memoryExpanded) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if companion.memoryEntries.isEmpty { Text(L10n.t("还没有保存阅读记忆。", "No saved reading memories yet.", lang)).foregroundStyle(.secondary) }
                        ForEach(companion.memoryEntries.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title).fontWeight(.medium).lineLimit(2)
                                Text(entry.capturedAt, style: .date).safapiFont().foregroundStyle(.secondary)
                                Text(entry.text).lineLimit(3).safapiFont()
                                HStack {
                                    Button(L10n.t("编辑", "Edit", lang)) { editing = entry }
                                    Button(L10n.t("删除", "Delete", lang), role: .destructive) { companion.deleteMemory(id: entry.id) }
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 230)
            }.onChange(of: memoryExpanded) { _, expanded in if expanded { companion.refreshMemoryForInspection() } }
            if let error = companion.learningError { Text(error).safapiFont().foregroundStyle(.orange) }
        }
        .onAppear { goals = companion.learningProfile.goals; interests = companion.learningProfile.interests }
        .sheet(item: $editing) { entry in MemoryEntryEditor(companion: companion, entry: entry) }
    }
}
private struct MemoryEntryEditor: View {
    @ObservedObject var companion: ReadingCompanion
    let entry: CompanionMemoryEntry
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.title).font(.headline)
            TextEditor(text: $text).frame(minHeight: 170).border(.quaternary)
            Text(L10n.t("最多2000字。来源、原始记录时间和所属对话保持不变。", "Up to 2,000 characters. Source URL, timestamp, and scope stay unchanged.", lang)).safapiFont().foregroundStyle(.secondary)
            if let error = companion.learningError { Text(error).safapiFont().foregroundStyle(.orange) }
            HStack { Button(L10n.t("取消", "Cancel", lang)) { dismiss() }; Spacer(); Button(L10n.t("保存", "Save", lang)) { companion.editMemory(id: entry.id, text: text); if companion.learningError == nil { dismiss() } }.disabled(text.isEmpty || text.count > 2000 || text.utf8.count > 12000) }
        }.padding().frame(width: 450)
        .onAppear { text = entry.text }
    }
}
