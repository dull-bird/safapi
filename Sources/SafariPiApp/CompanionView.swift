import SafariPiCore
import SwiftUI

struct CompanionView: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var tracker: SafariWindowTracker
    @ObservedObject var permissions: PermissionsManager
    @ObservedObject var safariBridge: AppleEventsSafariBridge
    @ObservedObject var tabMonitor: SafariTabMonitor
    @ObservedObject var piBackend: PiRpcClient

    @ObservedObject var presentation: CompanionPresentation
    @AppStorage("SafaPi.showProcessRecords") private var showProcessRecords = false
    @State private var memorySnapshot: ProcessMemorySnapshot? = MemoryMetrics.currentProcess()

    var body: some View {
        VStack(spacing: 0) {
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

            PiChatView(
                piBackend: piBackend,
                safariBridge: safariBridge,
                tabMonitor: tabMonitor,
                permissions: permissions,
                stagedAttachments: $presentation.stagedAttachments,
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
            memorySnapshot = MemoryMetrics.currentProcess()
        }
        .onChange(of: piBackend.connectionState) { _, _ in
            memorySnapshot = MemoryMetrics.currentProcess()
        }
    }

    // MARK: - Status Banners

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised")
                .foregroundStyle(.orange)
            Text("分屏缩放 Safari 与实时跟随需开启辅助功能权限")
                .safapiFont()
                .lineLimit(1)
            Spacer()
            Button("去授权") {
                permissions.requestAccessibilityPermission()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button("刷新") {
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
            Text("Safari 当前为原生全屏，退出全屏即可左右分屏")
                .safapiFont()
                .lineLimit(1)
            Spacer()
            Button("退出全屏并分屏") {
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
            Text("Safari 窗口尚未避让侧栏，点击重试分屏")
                .safapiFont()
                .lineLimit(1)
            Spacer()
            Button("立即分屏") {
                controller.snapNow()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.09))
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text("⌥⇧P 显隐")
                .safapiFont(.small)
                .foregroundStyle(.secondary)

            if piBackend.connectionState != .stopped {
                Text("，")
                    .safapiFont(.small)
                    .foregroundStyle(.tertiary)
                piFooterPill
            }

            Spacer()

            if let mem = memorySnapshot {
                Button {
                    memorySnapshot = MemoryMetrics.currentProcess()
                } label: {
                    Text("内存 \(mem.formattedPhysicalFootprint)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("点击刷新 SafaPi 当前进程物理内存占用 (phys_footprint)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var piFooterPill: some View {
        if let stats = piBackend.sessionStats,
           let ctx = stats.contextUsage,
           let pct = ctx.percent {
            Text("\(piBackend.displayedConversationScope == piBackend.conversationScope ? "上下文" : "后台会话上下文") \(Int(pct.rounded()))%，\(stats.totalTokens) tok")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        } else {
            Text("Pi \(piBackend.connectionState.label)")
                .safapiFont(.small)
                .foregroundStyle(.secondary)
        }
    }
}
