import SafariPiCore
import SwiftUI

struct SitePacksSettingsView: View {
    @ObservedObject var sitePacks: SitePackManager
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    @State private var expandedPackList = false

    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    private var enabledCount: Int {
        sitePacks.packs.filter { sitePacks.isEnabled($0.id) }.count
    }

    private var userPackCount: Int {
        sitePacks.packs.filter { $0.source == .user }.count
    }

    var body: some View {
        GroupBox(L10n.t("网站适配插件（Site Packs）", "Site Packs", lang)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Text(L10n.t(
                        "已启用 \(enabledCount)/\(sitePacks.packs.count) 个（用户扩展 \(userPackCount) 个）",
                        "\(enabledCount)/\(sitePacks.packs.count) active (\(userPackCount) custom)",
                        lang
                    ))
                    .safapiFont(.body, weight: .medium)
                    Spacer()
                    Button(L10n.t("重新加载", "Reload", lang)) {
                        sitePacks.reload()
                    }
                    .controlSize(.small)
                    Button(L10n.t("打开插件目录", "Open Folder", lang)) {
                        sitePacks.openUserDirectory()
                    }
                    .controlSize(.small)
                }

                Text(L10n.t(
                    "声明式 JSON 插件可为不同网站定制识别规则、快捷提问、只读字段提取与 A2UI 卡片，零任意脚本执行。",
                    "Declarative JSON packs customize site matching, prompts, read-only field extraction, and A2UI cards with zero arbitrary script execution.",
                    lang
                ))
                .safapiFont(.small)
                .foregroundStyle(.secondary)

                if !sitePacks.loadErrors.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.t("以下自定义插件未加载（配置或安全校验未通过）：", "Failed to load custom packs (validation errors):", lang))
                            .safapiFont(.small, weight: .semibold)
                            .foregroundStyle(.orange)
                        ForEach(sitePacks.loadErrors) { err in
                            Text("\(err.fileName): \(err.message)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }

                DisclosureGroup(
                    L10n.t("查看全部适配插件 (\(sitePacks.packs.count))", "Manage Site Packs (\(sitePacks.packs.count))", lang),
                    isExpanded: $expandedPackList
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(sitePacks.packs) { pack in
                            packRow(pack)
                        }
                    }
                    .padding(.top, 4)
                }
                .safapiFont()
            }
            .padding(.top, 4)
        }
        .onAppear {
            if userPackCount > 0 || !sitePacks.loadErrors.isEmpty {
                expandedPackList = true
            }
        }
    }

    private func packRow(_ pack: SitePack) -> some View {
        let enabled = Binding<Bool>(
            get: { sitePacks.isEnabled(pack.id) },
            set: { sitePacks.setEnabled($0, for: pack.id) }
        )
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(pack.name.text(for: lang))
                        .safapiFont(.small, weight: .semibold)
                    Text(pack.source == .user ? L10n.t("自定义", "Custom", lang) : L10n.t("内置", "Built-in", lang))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(pack.source == .user ? SafaPiTheme.accent : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(pack.source == .user ? SafaPiTheme.accent.opacity(0.14) : SafaPiTheme.tint))
                }
                if !pack.hostSummary.isEmpty {
                    Text(pack.hostSummary)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                let tags = pack.capabilityTags(language: lang)
                if !tags.isEmpty {
                    Text(tags.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Toggle("", isOn: enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 3)
    }
}
