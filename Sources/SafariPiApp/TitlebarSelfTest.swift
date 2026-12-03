import AppKit
import Foundation
import SwiftUI
import Darwin

@MainActor private final class TitlebarFixtureDelegate: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    func windowWillClose(_ notification: Notification) { onClose?() }
}

@MainActor private final class TitlebarFixtureState: ObservableObject {
    @Published var snapCount = 0
    @Published var newCount = 0
}

private struct TitlebarFixtureBodyView: View {
    @ObservedObject var presentation: CompanionPresentation
    @ObservedObject var state: TitlebarFixtureState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("标题栏布局测试").font(.headline)
            Text("此窗口仅测试标题栏，不连接 Safari 或 Pi。")
            Text("触发计数：分屏 \(state.snapCount)，新建 \(state.newCount)")
            Button("从输入区打开标签页") { presentation.openTabs() }
            Spacer()
        }.padding(14).frame(minWidth: 360, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
    }
}

struct TitlebarGeometryReport: Codable {
    let width: Int
    let chromeHeight: Double
    let verticalCenterDifference: Double
    let gapAfterTrafficLights: Double
    let gapBeforeActions: Double
    let passed: Bool
}

@MainActor func titlebarGeometry(_ window: NSWindow) -> TitlebarGeometryReport {
    window.contentView?.superview?.layoutSubtreeIfNeeded()
    let views = window.titlebarAccessoryViewControllers.map(\.view)
    let left = views.first { $0.identifier?.rawValue == "safapi.titlebar.identity" }
    let right = views.first { $0.identifier?.rawValue == "safapi.titlebar.actions" }
    let lights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    guard let left, let right, lights.count == 3 else { return .init(width: Int(window.frame.width), chromeHeight: 0, verticalCenterDifference: 0, gapAfterTrafficLights: 0, gapBeforeActions: 0, passed: false) }
    let l = left.convert(left.bounds, to: nil), r = right.convert(right.bounds, to: nil)
    let frames = lights.map { $0.convert($0.bounds, to: nil) }
    let vertical = frames.map { abs($0.midY - l.midY) }.max() ?? .infinity
    let gap = l.minX - (frames.map(\.maxX).max() ?? .infinity)
    let space = r.minX - l.maxX
    let chrome = window.frame.height - window.contentLayoutRect.height
    let good = vertical <= 2 && abs(l.midY - r.midY) <= 2 && gap >= 0 && space >= 8 && r.maxX <= window.frame.width && chrome >= 22 && chrome <= 32 && window.titleVisibility == .hidden && window.styleMask.contains(.closable)
    return .init(width: Int(window.frame.width), chromeHeight: chrome, verticalCenterDifference: vertical, gapAfterTrafficLights: gap, gapBeforeActions: space, passed: good)
}

/// Synthetic window only. No Pi, Safari access, app preferences, saved chats, permissions or network.
@MainActor func runTitlebarSelfTest() async -> Int32 {
    let window = CompanionPanel(contentRect: NSRect(x: 120, y: 180, width: 420, height: 360), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.title = "SafaPi titlebar fixture"; window.isMovableByWindowBackground = true
    window.hidesOnDeactivate = false; window.becomesKeyOnlyIfNeeded = false
    window.minSize = NSSize(width: 360, height: 300)
    window.maxSize = NSSize(width: 820, height: 1200)
    let ui = CompanionPresentation()
    window.onCancelOperation = {
        let hadPopover = ui.showsTabs || ui.showsSettings
        ui.closePopovers()
        return hadPopover
    }
    let state = TitlebarFixtureState()
    let hosting = NSHostingController(rootView: TitlebarFixtureBodyView(presentation: ui, state: state))
    window.contentViewController = hosting
    CompactTitlebar.install(on: window, identity: CompactTitlebarIdentity(status: "已分屏", color: .green),
        actions: CompactTitlebarActions(presentation: ui,
            snap: { state.snapCount += 1; print("TITLEBAR_ACTION snap fixture only count=\(state.snapCount)"); fflush(stdout) },
            newConversation: { state.newCount += 1; print("TITLEBAR_ACTION new fixture only count=\(state.newCount)"); fflush(stdout) },
            tabs: Text("标签预览测试，无真实浏览数据").padding(16),
            settings: Text("设置预览测试，不修改偏好").padding(16)))
    let live = CommandLine.arguments.contains("--show-fixture")
    if live {
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: false)
    }
    var reports: [TitlebarGeometryReport] = []
    for width in [360, 420, 820] {
        var frame = window.frame; frame.size.width = CGFloat(width); window.setFrame(frame, display: true)
        reports.append(titlebarGeometry(window))
    }
    if let data = try? JSONEncoder().encode(reports) { print(String(decoding: data, as: UTF8.self)) }
    guard reports.allSatisfy(\.passed) else { window.orderOut(nil); return 1 }
    if live {
        var frame = window.frame; frame.size.width = 420; window.setFrame(frame, display: true)
        let ready = "TITLEBAR_FIXTURE_READY pid=\(ProcessInfo.processInfo.processIdentifier) window=\(window.windowNumber) visible=\(window.isVisible) lifetimeSeconds=180\n"
        print(ready, terminator: ""); fflush(stdout)
        if let raw = ProcessInfo.processInfo.environment["SAFAPI_FIXTURE_READY_FD"], let fd = Int32(raw) {
            ready.withCString { _ = Darwin.write(fd, $0, strlen($0)) }; Darwin.close(fd)
        }
        let timer = Task { try? await Task.sleep(for: .seconds(180)) }
        let delegate = TitlebarFixtureDelegate(); delegate.onClose = { timer.cancel() }; window.delegate = delegate
        await timer.value
        withExtendedLifetime(delegate) {}
    }
    window.orderOut(nil)
    print("TITLEBAR_GEOMETRY_OK three widths, native traffic lights, single row, no model")
    return 0
}
