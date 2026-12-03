import SwiftUI
import SafariPiCore

struct DecisionSettingsView: View {
    @ObservedObject var backend: PiRpcClient
    @State private var key = ""
    var body: some View {
        GroupBox("Decision Model") {
            VStack(alignment: .leading, spacing: 8) {
                Text(backend.decisionStatus?.model ?? "Decision").font(.caption.weight(.medium))
                Text(backend.decisionError ?? backend.decisionStatus?.summary ?? "正在读取配置…")
                    .font(.caption).foregroundStyle(backend.decisionStatus?.last?.status == "ok" ? .green : .secondary)
                SecureField("独立的 Decision API Key", text: $key).textFieldStyle(.roundedBorder).privacySensitive()
                HStack {
                    Button("保存密钥") {
                        let supplied = key; key = ""
                        Task { await backend.saveDecisionKey(supplied) }
                    }.disabled(key.isEmpty || backend.decisionBusy)
                    Button("测试连接") { Task { await backend.testDecisionConnection() } }.disabled(backend.decisionBusy)
                    if backend.decisionBusy { ProgressView().controlSize(.small) }
                }.controlSize(.small)
                Text("使用独立 API 额度，沿用 Pi 的 Decision 凭据。连接测试只发送固定测试数据。").font(.caption2).foregroundStyle(.secondary)
            }.padding(.top, 4)
        }
        .task { await backend.refreshDecisionStatus() }
    }
}
