import AppKit
import SafariPiCore
import SwiftUI

struct BackendRuntimeManagerView: View {
    @ObservedObject var piBackend: PiRpcClient
    @ObservedObject var runtimeManager: AgentRuntimeManager

    @State private var showAllBackends = false

    var body: some View {
        let kind = piBackend.activeBackend
        let source = piBackend.runtimeSource(for: kind)
        let isolation = piBackend.configIsolation(for: kind)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("程序来源")
                    .safapiFont()
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { piBackend.runtimeSource(for: kind) },
                    set: { next in piBackend.setRuntimeSource(next, for: kind) }
                )) {
                    Text("系统已有 CLI").tag(BackendRuntimeSource.system)
                    if kind.preset.managedInstall != nil {
                        Text("SafaPi 托管隔离").tag(BackendRuntimeSource.managed)
                    }
                    Text("手动指定路径").tag(BackendRuntimeSource.custom)
                }
                .frame(width: 190)
                .controlSize(.small)
                .disabled(!piBackend.mayChangeNativeConfiguration)
            }

            if source == .managed, let spec = kind.preset.managedInstall {
                HStack(spacing: 8) {
                    if runtimeManager.installingBackends.contains(kind) {
                        ProgressView().controlSize(.small)
                    }
                    if let version = runtimeManager.managedVersions[kind] {
                        Text("已安装托管版 v\(version)（\(spec.npmPackage)）")
                            .safapiFont(.small)
                            .foregroundStyle(.green)
                    } else {
                        Text("尚未在 SafaPi 私有目录安装 \(spec.npmPackage)")
                            .safapiFont(.small)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if runtimeManager.managedPaths[kind] != nil {
                        Button("更新") {
                            installBackend(kind, switchToManaged: true)
                        }
                        .controlSize(.mini)
                        .disabled(runtimeManager.installingBackends.contains(kind))

                        Button("卸载") {
                            try? runtimeManager.uninstall(kind)
                            piBackend.refreshBackendDetection()
                        }
                        .controlSize(.mini)
                        .disabled(runtimeManager.installingBackends.contains(kind) || !piBackend.mayChangeNativeConfiguration)
                    } else {
                        Button("一键隔离安装") {
                            installBackend(kind, switchToManaged: true)
                        }
                        .controlSize(.mini)
                        .disabled(runtimeManager.installingBackends.contains(kind))
                    }
                }
            } else if source == .custom {
                HStack(spacing: 6) {
                    Text(piBackend.customBinaryPath(for: kind) ?? "未选择可执行文件")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("选择文件…") {
                        chooseCustomBinary(for: kind)
                    }
                    .controlSize(.mini)
                    .disabled(!piBackend.mayChangeNativeConfiguration)
                }
            } else if kind == .agy {
                Text("AGY 需通过 Antigravity 官方安装器安装，可选择系统路径或手动指定路径。")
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
                Text("配置与凭据")
                    .safapiFont()
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(
                    get: { piBackend.configIsolation(for: kind) },
                    set: { next in piBackend.setConfigIsolation(next, for: kind) }
                )) {
                    Text("复用系统登录态（只读）").tag(BackendConfigIsolation.sharedReadOnly)
                    Text("完全隔离配置目录").tag(BackendConfigIsolation.isolated)
                }
                .frame(width: 190)
                .controlSize(.small)
                .disabled(!piBackend.mayChangeNativeConfiguration)
            }

            if isolation == .isolated {
                VStack(alignment: .leading, spacing: 4) {
                    Text("隔离目录：\(piBackend.runtimePaths.isolatedProfileDirectory(for: kind).path)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 8) {
                        Button("打开配置目录") {
                            runtimeManager.openIsolatedProfileDirectory(for: kind)
                        }
                        .controlSize(.mini)

                        Button("清空隔离配置") {
                            if kind == piBackend.activeBackend && piBackend.connectionState != .stopped {
                                piBackend.stop()
                            }
                            try? runtimeManager.resetIsolatedProfile(for: kind)
                        }
                        .controlSize(.mini)
                        .disabled(!piBackend.mayChangeNativeConfiguration)
                    }
                }
                Text("独立配置目录会覆盖子进程凭据与配置环境变量，与终端已有登录及设置完全物理隔离。")
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
            } else {
                Text("复用模式会读取终端现有登录凭证，但绝不修改 ~/.pi/agent/settings.json 等全局配置文件。")
                    .safapiFont(.small)
                    .foregroundStyle(.secondary)
            }

            DisclosureGroup("管理全部后端运行时（托管目录）", isExpanded: $showAllBackends) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AgentBackendKind.allCases) { item in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.displayName)
                                    .safapiFont(.small, weight: .medium)
                                let sysFound = runtimeManager.systemPaths[item] != nil
                                let managedVer = runtimeManager.managedVersions[item]
                                let summary = [
                                    sysFound ? "系统已有" : "系统未安装",
                                    managedVer.map { "托管 v\($0)" } ?? (item.preset.managedInstall == nil ? "仅支持系统/手动" : "未装托管版")
                                ].joined(separator: "，")
                                Text(summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.preset.managedInstall != nil {
                                if runtimeManager.installingBackends.contains(item) {
                                    ProgressView().controlSize(.mini)
                                } else if runtimeManager.managedPaths[item] != nil {
                                    Button("更新") {
                                        installBackend(item, switchToManaged: false)
                                    }
                                    .controlSize(.mini)
                                    Button("卸载") {
                                        try? runtimeManager.uninstall(item)
                                        if piBackend.runtimeSource(for: item) == .managed {
                                            piBackend.setRuntimeSource(.system, for: item)
                                        } else {
                                            piBackend.refreshBackendDetection()
                                        }
                                    }
                                    .controlSize(.mini)
                                    .disabled(!piBackend.mayChangeNativeConfiguration)
                                } else {
                                    Button("安装") {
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
                    Text("托管版本安装于 ~/Library/Application Support/SafariPi/runtimes/，绝不写入 npm 全局目录。")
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
        panel.prompt = "选择"
        if let existing = piBackend.customBinaryPath(for: kind) {
            panel.directoryURL = URL(fileURLWithPath: existing).deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            piBackend.setCustomBinaryPath(url.path, for: kind)
        }
    }
}
