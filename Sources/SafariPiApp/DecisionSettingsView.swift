import SwiftUI
import SafariPiCore

struct DecisionSettingsView: View {
    @ObservedObject var backend: PiRpcClient
    @State private var key = ""
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        GroupBox("Decision Model") {
            VStack(alignment: .leading, spacing: 8) {
                Text(backend.decisionStatus?.model ?? "Decision").font(.caption.weight(.medium))
                Text(backend.decisionError ?? backend.decisionStatus?.summary(for: lang) ?? L10n.t("正在读取配置…", "Loading configuration…", lang))
                    .font(.caption).foregroundStyle(backend.decisionStatus?.last?.status == "ok" ? .green : .secondary)
                SecureField(L10n.t("独立的 Decision API Key", "Separate Decision API Key", lang), text: $key).textFieldStyle(.roundedBorder).privacySensitive()
                HStack {
                    Button(L10n.t("保存密钥", "Save Key", lang)) {
                        let supplied = key; key = ""
                        Task { await backend.saveDecisionKey(supplied) }
                    }.disabled(key.isEmpty || backend.decisionBusy)
                    Button(L10n.t("测试连接", "Test Connection", lang)) { Task { await backend.testDecisionConnection() } }.disabled(backend.decisionBusy)
                    if backend.decisionBusy { ProgressView().controlSize(.small) }
                }.controlSize(.small)
                Text(L10n.t("使用独立 API 额度，沿用 Pi 的 Decision 凭据。连接测试只发送固定测试数据。", "Uses separate API quota via Pi Decision credentials. Test sends fixed synthetic data only.", lang)).font(.caption2).foregroundStyle(.secondary)
            }.padding(.top, 4)
        }
        .task { await backend.refreshDecisionStatus() }
    }
}
