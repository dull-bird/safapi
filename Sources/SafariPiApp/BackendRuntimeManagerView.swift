import AppKit
import SafariPiCore
import SwiftUI

struct BackendRuntimeManagerView: View {
    @ObservedObject var piBackend: PiRpcClient
    @ObservedObject var runtimeManager: AgentRuntimeManager

    @State private var showAllBackends = false
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    var body: some View {
        let kind = piBackend.activeBackend
        let source = piBackend.runtimeSource(for: kind)
        let isolation = piBackend.configIsolation(for: kind)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("程序来源", "Runtime Source", lang))
                    .safapiFont()
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { piBackend.runtimeSource(for: kind) },
                    set: { next in piBackend.setRuntimeSource(next, for: kind) }
                )) {
                    Text(L10n.t("系统已有 CLI", "System CLI", lang)).tag(BackendRuntimeSource.system)
                    if kind.preset.managedInstall != nil {
                        Text(L10n.t("SafaPi 托管隔离", "SafaPi Managed", lang)).tag(BackendRuntimeSource.managed)
                    }
                    Text(L10n.t("手动指定路径", "Custom Path", lang)).tag(BackendRuntimeSource.custom)
                }
                .frame(width: 190)
                .controlSize(.small)
                .disabled(!piBackend.maySwitchBackendOrRuntime)
            }

            if source == .managed, let spec = kind.preset.managedInstall {
                HStack(spacing: 8) {
                    if runtimeManager.installingBackends.contains(kind) {
                        ProgressView().controlSize(.small)
                    }
                    if let version = runtimeManager.managedVersions[kind] {
                        Text(L10n.t("已安装托管版 v\(version)（\(spec.npmPackage)）", "Installed managed v\(version) (\(spec.npmPackage))", lang))
                            .safapiFont(.small)
                            .foregroundStyle(.green)
                    } else {
                        Text(L10n.t("尚未在 SafaPi 私有目录安装 \(spec.npmPackage)", "\(spec.npmPackage) not installed in SafaPi runtimes", lang))
                            .safapiFont(.small)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if runtimeManager.managedPaths[kind] != nil {
                        Button(L10n.t("更新", "Update", lang)) {
                            installBackend(kind, switchToManaged: true)
                        }
                        .controlSize(.mini)
                        .disabled(runtimeManager.installingBackends.contains(kind))

                        Button(L10n.t("卸载", "Uninstall", lang)) {
                            try? runtimeManager.uninstall(kind)
                            piBackend.refreshBackendDetection()
                        }
                        .controlSize(.mini)
                        .disabled(runtimeManager.installingBackends.contains(kind) || !piBackend.maySwitchBackendOrRuntime)
                    } else {
                        Button(L10n.t("一键隔离安装", "Install Isolated", lang)) {
                            installBackend(kind, switchToManaged: true)
                        }
                        .controlSize(.mini)
                        .disabled(runtimeManager.installingBackends.contains(kind))
                    }
                }
            } else if source == .custom {
                HStack(spacing: 6) {
                    Text(piBackend.customBinaryPath(for: kind).map { ($0 as NSString).abbreviatingWithTildeInPath } ?? L10n.t("未选择可执行文件", "No executable selected", lang))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(L10n.t("选择文件…", "Choose…", lang)) {
                        chooseCustomBinary(for: kind)
                    }
                    .controlSize(.mini)
                    .disabled(!piBackend.maySwitchBackendOrRuntime)
                }
            } else if kind == .agy {
                Text(L10n.t("AGY 需通过 Antigravity 官方安装器安装，可选择系统路径或手动指定路径。", "AGY uses the official Antigravity binary from PATH or a custom path.", lang))
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
            }

            if let status = runtimeManager.statusMessages[kind], !status.isEmpty {
                Text(status)
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
            }
            if let error = runtimeManager.errorMessages[kind], !error.isEmpty {
                Text(error)
                    .safapiFont(.small)
                    .foregroundStyle(.red)
            }

            HStack {
                Text(L10n.t("配置与凭据", "Config Profile", lang))
                    .safapiFont()
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { piBackend.configIsolation(for: kind) },
                    set: { next in piBackend.setConfigIsolation(next, for: kind) }
                )) {
                    Text(L10n.t("复用系统登录态（只读）", "Shared (Read-Only)", lang)).tag(BackendConfigIsolation.sharedReadOnly)
                    Text(L10n.t("完全隔离配置目录", "Isolated Profile", lang)).tag(BackendConfigIsolation.isolated)
                }
                .frame(width: 190)
                .controlSize(.small)
                .disabled(!piBackend.maySwitchBackendOrRuntime)
            }

            if isolation == .isolated {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("隔离目录：\(piBackend.runtimePaths.isolatedProfileDirectory(for: kind).path)", "Profile dir: \(piBackend.runtimePaths.isolatedProfileDirectory(for: kind).path)", lang))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 8) {
                        Button(L10n.t("打开配置目录", "Open Folder", lang)) {
                            runtimeManager.openIsolatedProfileDirectory(for: kind)
                        }
                        .controlSize(.mini)

                        Button(L10n.t("清空隔离配置", "Reset Profile", lang)) {
                            if kind == piBackend.activeBackend && piBackend.connectionState != .stopped {
                                piBackend.stop()
                            }
                            try? runtimeManager.resetIsolatedProfile(for: kind)
                        }
                        .controlSize(.mini)
                        .disabled(!piBackend.maySwitchBackendOrRuntime)
                    }
                }
                Text(L10n.t("独立配置目录会覆盖子进程凭据与配置环境变量，与终端已有登录及设置完全物理隔离。", "Overrides child config/auth env vars so sessions remain isolated from terminal configs.", lang))
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
            } else {
                Text(L10n.t("复用模式会读取终端现有登录凭证，但绝不修改 ~/.pi/agent/settings.json 等全局配置文件。", "Reads terminal credentials strictly read-only without modifying ~/.pi/agent/settings.json or global configs.", lang))
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup(L10n.t("管理全部后端运行时（托管目录）", "Manage All Managed Runtimes", lang), isExpanded: $showAllBackends) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AgentBackendKind.allCases) { item in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.displayName)
                                    .safapiFont(.small, weight: .medium)
                                let sysFound = runtimeManager.systemPaths[item] != nil
                                let managedVer = runtimeManager.managedVersions[item]
                                let summary = [
                                    sysFound ? L10n.t("系统已有", "System OK", lang) : L10n.t("系统未安装", "System missing", lang),
                                    managedVer.map { L10n.t("托管 v\($0)", "Managed v\($0)", lang) } ?? (item.preset.managedInstall == nil ? L10n.t("仅支持系统/手动", "System/Custom only", lang) : L10n.t("未装托管版", "Not managed", lang))
                                ].joined(separator: L10n.t("，", ", ", lang))
                                Text(summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.preset.managedInstall != nil {
                                if runtimeManager.installingBackends.contains(item) {
                                    ProgressView().controlSize(.mini)
                                } else if runtimeManager.managedPaths[item] != nil {
                                    Button(L10n.t("更新", "Update", lang)) {
                                        installBackend(item, switchToManaged: false)
                                    }
                                    .controlSize(.mini)
                                    Button(L10n.t("卸载", "Uninstall", lang)) {
                                        try? runtimeManager.uninstall(item)
                                        if piBackend.runtimeSource(for: item) == .managed {
                                            piBackend.setRuntimeSource(.system, for: item)
                                        } else {
                                            piBackend.refreshBackendDetection()
                                        }
                                    }
                                    .controlSize(.mini)
                                    .disabled(!piBackend.maySwitchBackendOrRuntime)
                                } else {
                                    Button(L10n.t("安装", "Install", lang)) {
                                        installBackend(item, switchToManaged: true)
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                        if item != AgentBackendKind.allCases.last {
                            Divider()
                        }
                    }
                    Text(L10n.t("托管版本安装于 ~/Library/Application Support/SafariPi/runtimes/，绝不写入 npm 全局目录。", "Installed under ~/Library/Application Support/SafariPi/runtimes/ without touching global npm.", lang))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                .padding(.top, 4)
            }
            .safapiFont(.small)
        }
    }

    private func installBackend(_ kind: AgentBackendKind, switchToManaged: Bool) {
        Task {
            do {
                _ = try await runtimeManager.installOrUpdate(kind)
                if switchToManaged {
                    piBackend.setRuntimeSource(.managed, for: kind)
                } else {
                    piBackend.refreshBackendDetection()
                }
            } catch {}
        }
    }

    private func chooseCustomBinary(for kind: AgentBackendKind) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("选择", "Choose", lang)
        if let existing = piBackend.customBinaryPath(for: kind) {
            panel.directoryURL = URL(fileURLWithPath: existing).deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            piBackend.setCustomBinaryPath(url.path, for: kind)
        }
    }
}
