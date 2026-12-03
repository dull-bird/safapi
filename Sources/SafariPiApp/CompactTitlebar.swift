import AppKit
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
    let snap: () -> Void
    let newConversation: () -> Void
    let tabs: Tabs
    let settings: Settings
    var body: some View {
        HStack(spacing: 4) {
            action("rectangle.split.2x1", "自动分屏吸附 Safari", perform: snap)
            action("square.stack", "浏览 Safari 标签页") { presentation.toggleTabs() }
                .popover(isPresented: $presentation.showsTabs, arrowEdge: .bottom) { tabs }
            action("square.and.pencil", "新建 Pi 对话", perform: newConversation)
                .disabled(!presentation.canStartNewConversation)
            action("ellipsis.circle", "SafaPi 设置") { presentation.toggleSettings() }
                .popover(isPresented: $presentation.showsSettings, arrowEdge: .bottom) { settings }
        }.font(.system(size: 12)).padding(.horizontal, 2)
    }
    private func action(_ symbol: String, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: symbol).frame(width: 24, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}

struct CompanionTitlebarIdentity: View {
    @ObservedObject var controller: CompanionPanelController
    @ObservedObject var tracker: SafariWindowTracker
    @ObservedObject var permissions: PermissionsManager
    private var state: (String, Color) {
        if !permissions.isAccessibilityTrusted { return ("需授权", .orange) }
        if !tracker.isSafariRunning { return ("待连接", .secondary) }
        if tracker.trackedWindow == nil { return ("待窗口", .secondary) }
        if controller.isSafariInFullScreen { return ("全屏", .blue) }
        if controller.isOverlappingSafariWarning { return ("待分屏", .orange) }
        switch controller.currentPlacementMode {
        case .sideBySide, .shrunkSafariSideBySide: return ("已分屏", .green)
        case .fullScreenOverlay: return ("全屏浮层", .blue)
        case .narrowOverlay: return ("窄屏浮层", .orange)
        }
    }
    var body: some View { CompactTitlebarIdentity(status: state.0, color: state.1) }
}
