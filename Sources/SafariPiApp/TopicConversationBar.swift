import SafariPiCore
import SwiftUI

struct TopicConversationBar: View {
    @ObservedObject var workspace: TopicWorkspace
    @ObservedObject var backend: PiRpcClient
    @ObservedObject var tabs: SafariTabMonitor
    var onNewConversation: () -> Void = {}
    @State private var showingHistory = false

    private var barIcon: String {
        if workspace.isViewingHistoricalOverride { return "clock.arrow.circlepath" }
        if workspace.activeNativeTabGroup != nil { return "rectangle.stack" }
        return "bubble.left.and.text.bubble.right"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label(workspace.title, systemImage: barIcon)
                    .safapiFont(.body, weight: .medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(contextHelpText)

                Spacer(minLength: 4)

                if workspace.isViewingHistoricalOverride {
                    Button("回到当前页") {
                        workspace.returnToCurrentPage(registry: tabs.registry)
                    }
                    .controlSize(.mini)
                    .help("切回当前 Safari 网页或标签页组对应的会话")
                }

                Button {
                    onNewConversation()
                } label: {
                    Label("新对话", systemImage: "square.and.pencil")
                }
                .controlSize(.mini)
                .help("保留当前记录并开启新对话 (⌘N)")

                Button {
                    showingHistory.toggle()
                } label: {
                    Label("历史", systemImage: "clock.arrow.circlepath")
                }
                .controlSize(.mini)
                .help("查看、搜索、新建或删除历史会话")
                .popover(isPresented: $showingHistory, arrowEdge: .bottom) {
                    ConversationHistoryView(
                        archive: backend.conversations,
                        workspace: workspace,
                        backend: backend,
                        tabs: tabs,
                        onNewConversation: onNewConversation,
                        onClose: { showingHistory = false }
                    )
                }
            }

            Text(contextBoundaryText)
                .safapiFont(.small)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if backend.isSwitchingConversation {
                Text(backend.conversationError ?? (backend.isRunningConversationInBackground
                    ? backend.backgroundConversationStatus : "切换会话中，暂不发送…"))
                    .safapiFont(.small)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private var contextBoundaryText: String {
        if workspace.isViewingHistoricalOverride {
            return "正在查看所选历史会话，可“回到当前页”。"
        }
        if workspace.activeNativeTabGroup != nil {
            return "按组名匹配，身份未核实；可选“历史”或“新对话”。"
        }
        if tabs.registry.activeTab != nil {
            return "按网页地址匹配，非标签身份；可选“历史”或“新对话”。"
        }
        return "独立对话，可从“历史”选择记录。"
    }

    private var contextHelpText: String {
        if workspace.isViewingHistoricalOverride {
            return "正在查看所选历史会话，未跟随当前网页或组名；切换标签页或点击“回到当前页”恢复按线索匹配。"
        }
        if let group = workspace.activeNativeTabGroup {
            return "按检测到的标签页组名称“\(group)”匹配会话，未核实稳定分组或个人资料身份；同名组、重命名或个人资料不符时，请从“历史”选择或“新对话”分开。"
        }
        return "按网页地址与已打开链接线索匹配会话，不证明物理标签、重排或跨重启身份；如有不符，请从“历史”选择或“新对话”分开。"
    }
}
