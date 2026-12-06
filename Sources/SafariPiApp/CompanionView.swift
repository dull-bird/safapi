import SafariPiCore
import SwiftUI

struct CompanionView: View {
    let controller: CompanionPanelController
    let tracker: SafariWindowTracker
    let permissions: PermissionsManager
    let safariBridge: AppleEventsSafariBridge
    let tabMonitor: SafariTabMonitor
    let piBackend: PiRpcClient

    var translator: PageTranslationController? = nil
    @ObservedObject var presentation: CompanionPresentation
    @AppStorage("SafaPi.showProcessRecords") private var showProcessRecords = false
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }

    var body: some View {
        VStack(spacing: 0) {
            CompanionStatusBannerView(
                controller: controller,
                tracker: tracker,
                permissions: permissions,
                lang: lang
            )

            PiChatView(
                piBackend: piBackend,
                safariBridge: safariBridge,
                tabMonitor: tabMonitor,
                permissions: permissions,
                stagedAttachments: $presentation.stagedAttachments,
                translator: translator,
                composerFocusNonce: presentation.composerFocusNonce,
                onStageAttachment: presentation.stage,
                onOpenTabsPopover: presentation.openTabs,
                onNewConversation: controller.startNewPiSession,
                onTakeDeferredAttachments: presentation.takeDeferredAttachments
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showProcessRecords { Divider(); footerBar }
        }
        .frame(minWidth: 300, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity)
        .background(SafaPiTheme.paper)
        .safapiFont()
        .onAppear {
            permissions.refresh()
        }
    }

    private var footerBar: some View {
        CompanionDiagnosticsFooter(controller: controller, piBackend: piBackend, lang: lang)
    }
}

private struct CompanionStatusBannerView: View {
    @ObservedObject var controller: CompanionPanelController
    let tracker: SafariWindowTracker
    @ObservedObject var permissions: PermissionsManager
    let lang: ResolvedAppLanguage

    var body: some View {
        if !permissions.isAccessibilityTrusted {
            accessibilityBanner
            Divider()
        } else if controller.isSafariInFullScreen {
            fullScreenSplitBanner
            Divider()
        } else if controller.isOverlappingSafariWarning {
            overlapWarningBanner
            Divider()
        }
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised")
                .foregroundStyle(.orange)
            Text(L10n.t("分屏缩放 Safari 与实时跟随需开启辅助功能权限", "Accessibility access is needed to dock & resize Safari", lang))
                .safapiFont()
                .lineLimit(1)
            Spacer()
            Button(L10n.t("去授权", "Grant", lang)) {
                permissions.requestAccessibilityPermission()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button(L10n.t("刷新", "Refresh", lang)) {
                permissions.refresh()
                if permissions.isAccessibilityTrusted {
                    controller.snapNow()
                }
            }
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.08))
    }

    private var fullScreenSplitBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .foregroundStyle(.blue)
            Text(L10n.t("Safari 当前为原生全屏，退出全屏即可左右分屏", "Safari is full screen; exit to tile side by side", lang))
                .safapiFont()
                .lineLimit(1)
            Spacer()
            Button(L10n.t("退出全屏并分屏", "Exit & Tile", lang)) {
                controller.exitSafariFullScreenAndSplit()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.blue.opacity(0.08))
    }

    private var overlapWarningBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(L10n.t("Safari 窗口尚未避让侧栏，点击重试分屏", "Safari overlaps the sidebar; click to re-dock", lang))
                .safapiFont()
                .lineLimit(1)
            Spacer()
            Button(L10n.t("立即分屏", "Re-dock", lang)) {
                controller.snapNow()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.09))
    }
}

private struct CompanionDiagnosticsFooter: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var piBackend: PiRpcClient
    let lang: ResolvedAppLanguage
    @State private var memorySnapshot: ProcessMemorySnapshot? = MemoryMetrics.currentProcess()

    var body: some View {
        HStack(spacing: 8) {
            Text(L10n.t("\(controller.toggleShortcut.displayString) 显隐", "\(controller.toggleShortcut.displayString) Toggle", lang))
                .safapiFont(.small)
                .foregroundStyle(.secondary)

            if piBackend.connectionState != .stopped {
                Text(L10n.t("，", ", ", lang))
                    .safapiFont(.small)
                    .foregroundStyle(.tertiary)
                piFooterPill
            }

            Spacer()

            if let mem = memorySnapshot {
                Button {
                    memorySnapshot = MemoryMetrics.currentProcess()
                } label: {
                    Text(L10n.t("内存 \(mem.formattedPhysicalFootprint)", "Mem \(mem.formattedPhysicalFootprint)", lang))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.t("点击刷新 SafaPi 当前进程物理内存占用 (phys_footprint)", "Refresh SafaPi physical memory footprint", lang))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .onAppear {
            memorySnapshot = MemoryMetrics.currentProcess()
        }
        .onChange(of: piBackend.connectionState) { _, _ in
            memorySnapshot = MemoryMetrics.currentProcess()
        }
    }

    @ViewBuilder
    private var piFooterPill: some View {
        if let stats = piBackend.sessionStats,
           let ctx = stats.contextUsage,
           let pct = ctx.percent {
            Text(L10n.t(
                "\(piBackend.displayedConversationScope == piBackend.conversationScope ? "上下文" : "后台会话上下文") \(Int(pct.rounded()))%，\(stats.totalTokens) tok",
                "\(piBackend.displayedConversationScope == piBackend.conversationScope ? "Context" : "Background context") \(Int(pct.rounded()))%, \(stats.totalTokens) tok",
                lang
            ))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        } else {
            Text("\(piBackend.activeBackend.shortName) \(piBackend.connectionState.label(for: lang))")
                .safapiFont(.small)
                .foregroundStyle(.secondary)
        }
    }
}
