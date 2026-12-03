import SwiftUI
import SafariPiCore

struct LearningSettingsView: View {
    @ObservedObject var companion: ReadingCompanion
    @State private var goals = ""
    @State private var interests = ""
    @State private var editing: CompanionMemoryEntry?
    @State private var memoryExpanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("视频 AI 提前准备", isOn: $companion.videoAIEnabled)
            Text("默认仅在支持的视频详情页实际播放后准备；首页、推荐流与预览不启用。使用 " + ReadingCompanion.videoPreparationModel + "；少量视频字幕证据会发送给此模型，到点不调用模型。可关闭，暂停与忽略网站始终优先。")
                .safapiFont().foregroundStyle(.secondary)
            Toggle("打开网页自动生成摘要", isOn: $companion.proactiveEnabled)
                .onChange(of: companion.proactiveEnabled) { _, enabled in if enabled { companion.globalObservation = true } }
            Text("开启后，当前网页的少量正文片段、可用字幕和背景偏好会发送给所选模型，用于生成简短摘要与快捷选项。可随时关闭或暂停。")
                .safapiFont().foregroundStyle(.secondary)
            if !companion.proactiveStatus.isEmpty { Text(companion.proactiveStatus).safapiFont().foregroundStyle(.secondary) }
            DisclosureGroup("自动摘要说明") {
                Text("每个网页只自动生成一次，不设每小时或24小时次数限制；内容过长会自动截断后再读取。准备期间若页面更新，会自动按最新内容最多重新读取2次。换页、切换会话或停止会取消。视频时间提示提前准备，播放到点不调用模型。")
                    .safapiFont().foregroundStyle(.secondary)
            }
            DisclosureGroup("背景偏好（可选）") {
                VStack(alignment: .leading, spacing: 7) {
                    Text("这些信息由你编辑，会作为各会话的参考背景。每项最多2000字，模型每次使用至多1000字。")
                        .safapiFont().foregroundStyle(.secondary)
                    Text("当前目标")
                    TextEditor(text: $goals).frame(height: 65).border(.quaternary)
                    Text("关注领域")
                    TextEditor(text: $interests).frame(height: 65).border(.quaternary)
                    HStack {
                        Button("保存资料") { companion.saveLearningProfile(goals: goals, interests: interests) }
                            .disabled(goals.count > 2000 || interests.count > 2000)
                        Button("清空资料", role: .destructive) { companion.clearLearningProfile(); goals = companion.learningProfile.goals; interests = companion.learningProfile.interests }
                    }
                    Text("清空会影响之后的资料使用，已发送的内容和独立保存的对话不会一并删除。")
                        .safapiFont().foregroundStyle(.secondary)
                }
            }
            DisclosureGroup("查看和编辑阅读记忆", isExpanded: $memoryExpanded) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if companion.memoryEntries.isEmpty { Text("还没有保存阅读记忆。").foregroundStyle(.secondary) }
                        ForEach(companion.memoryEntries.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title).fontWeight(.medium).lineLimit(2)
                                Text(entry.capturedAt, style: .date).safapiFont().foregroundStyle(.secondary)
                                Text(entry.text).lineLimit(3).safapiFont()
                                HStack {
                                    Button("编辑") { editing = entry }
                                    Button("删除", role: .destructive) { companion.deleteMemory(id: entry.id) }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(entry.title).font(.headline)
            TextEditor(text: $text).frame(minHeight: 170).border(.quaternary)
            Text("最多2000字。来源、原始记录时间和所属对话保持不变。").safapiFont().foregroundStyle(.secondary)
            if let error = companion.learningError { Text(error).safapiFont().foregroundStyle(.orange) }
            HStack { Button("取消") { dismiss() }; Spacer(); Button("保存") { companion.editMemory(id: entry.id, text: text); if companion.learningError == nil { dismiss() } }.disabled(text.isEmpty || text.count > 2000 || text.utf8.count > 12000) }
        }.padding().frame(width: 450)
        .onAppear { text = entry.text }
    }
}
