import AppKit
import SafariPiCore
import SwiftUI

private final class DraggableTitlebarHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}

/// AppKit owns traffic lights, dragging, safe-area and resizing; no fake controls or fixed leading spacer.
@MainActor enum CompactTitlebar {
    static let identityWidth: CGFloat = 126
    static let actionsWidth: CGFloat = 116
    static func install<Identity: View, Actions: View>(on window: NSWindow, identity: Identity, actions: Actions) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        for (edge, width, content) in [(NSLayoutConstraint.Attribute.left, identityWidth, AnyView(identity)), (.right, actionsWidth, AnyView(actions))] {
            let accessory = NSTitlebarAccessoryViewController()
            accessory.layoutAttribute = edge // .bottom would create another row.
            let view = DraggableTitlebarHostingView(rootView: content.frame(maxWidth: .infinity, maxHeight: .infinity))
            view.frame = NSRect(x: 0, y: 0, width: width, height: 22)
            view.identifier = NSUserInterfaceItemIdentifier(edge == .left ? "safapi.titlebar.identity" : "safapi.titlebar.actions")
            accessory.view = view
            window.addTitlebarAccessoryViewController(accessory)
        }
    }
}

struct CompactTitlebarIdentity: View {
    let status: String
    let color: Color
    var body: some View {
        HStack(spacing: 6) {
            Text("SafaPi").font(.system(size: 13, weight: .semibold)).layoutPriority(1)
            Text(status).font(.system(size: 10, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(color.opacity(0.12), in: Capsule()).foregroundStyle(color).help(status)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CompactTitlebarActions<Tabs: View, Settings: View>: View {
    @ObservedObject var presentation: CompanionPresentation
    var showSnap: Bool = false
    let snap: () -> Void
    let newConversation: () -> Void
    let tabs: Tabs
    let settings: Settings
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    var body: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            if showSnap {
                action("rectangle.split.2x1", L10n.t("重新吸附并分屏 Safari", "Re-dock beside Safari", lang), perform: snap)
            }
            action("square.stack", L10n.t("浏览 Safari 标签页", "Browse Safari Tabs", lang)) { presentation.toggleTabs() }
                .popover(isPresented: $presentation.showsTabs, arrowEdge: .bottom) { tabs }
            action("square.and.pencil", L10n.t("新建对话 (⌘N)", "New Conversation (⌘N)", lang), perform: newConversation)
                .disabled(!presentation.canStartNewConversation)
            action("ellipsis.circle", L10n.t("SafaPi 设置", "SafaPi Settings", lang)) { presentation.toggleSettings() }
                .popover(isPresented: $presentation.showsSettings, arrowEdge: .bottom) { settings }
        }.font(.system(size: 12)).padding(.horizontal, 2)
    }
    private func action(_ symbol: String, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: symbol).frame(width: 24, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}

@MainActor
struct CompanionTitlebarActions<Tabs: View, Settings: View>: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var tracker: SafariWindowTracker
    @ObservedObject var presentation: CompanionPresentation
    let snap: () -> Void
    let newConversation: () -> Void
    let tabs: Tabs
    let settings: Settings
    private var needsSnapButton: Bool {
        tracker.trackedWindow != nil && (
            controller.isSafariInFullScreen
            || controller.isOverlappingSafariWarning
            || (controller.currentPlacementMode != .sideBySide && controller.currentPlacementMode != .shrunkSafariSideBySide)
        )
    }
    var body: some View {
        CompactTitlebarActions(
            presentation: presentation,
            showSnap: needsSnapButton,
            snap: snap,
            newConversation: newConversation,
            tabs: tabs,
            settings: settings
        )
    }
}

struct CompanionTitlebarIdentity: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var tracker: SafariWindowTracker
    @ObservedObject var permissions: PermissionsManager
    @AppStorage(AppLanguage.defaultsKey) private var appLanguageRaw = AppLanguage.zhHans.rawValue
    private var lang: ResolvedAppLanguage { AppLanguage.from(raw: appLanguageRaw).resolved() }
    private var state: (String, Color) {
        if !permissions.isAccessibilityTrusted { return (L10n.t("需授权", "Access Needed", lang), .orange) }
        if !tracker.isSafariRunning { return (L10n.t("待连接", "Waiting", lang), .secondary) }
        if tracker.trackedWindow == nil { return (L10n.t("待窗口", "No Window", lang), .secondary) }
        if controller.isSafariInFullScreen { return (L10n.t("全屏", "Full Screen", lang), .blue) }
        if controller.isOverlappingSafariWarning { return (L10n.t("待分屏", "Overlap", lang), .orange) }
        switch controller.currentPlacementMode {
        case .sideBySide, .shrunkSafariSideBySide: return (L10n.t("已分屏", "Docked", lang), .green)
        case .fullScreenOverlay: return (L10n.t("全屏浮层", "Overlay", lang), .blue)
        case .narrowOverlay: return (L10n.t("窄屏浮层", "Compact", lang), .orange)
        }
    }
    var body: some View { CompactTitlebarIdentity(status: state.0, color: state.1) }
}
