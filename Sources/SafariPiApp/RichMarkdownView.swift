import AppKit
import SafariPiCore
import SwiftUI
import WebKit

/// Local-only rendering. No webpage is loaded into this view; all assets are bundled.
struct RichMarkdownView: View {
    @Environment(\.openURL) private var openURL
    let source: String
    let fontSize: CGFloat
    @State private var height: CGFloat = 32
    @State private var failed = false
    var body: some View {
        if failed { Text(verbatim: source).font(.system(size: fontSize)).textSelection(.enabled) }
        else { MarkdownWebView(source: source, fontSize: fontSize, height: $height, failed: $failed, openLink: { openURL($0) })
            .frame(height: min(30_000, max(20, height))) }
    }
}

private struct MarkdownWebView: NSViewRepresentable {
    let source: String
    let fontSize: CGFloat
    @Binding var height: CGFloat
    @Binding var failed: Bool
    let openLink: (URL) -> Void
    private static let store = WKWebsiteDataStore.nonPersistent()

    func makeCoordinator() -> Coordinator { Coordinator(height: $height, failed: $failed, openLink: openLink) }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Self.store
        configuration.setURLSchemeHandler(MarkdownAssets(), forURLScheme: "safapi-render")
        configuration.userContentController.add(context.coordinator, name: "safapiMarkdown")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        context.coordinator.view = view
        view.load(URLRequest(url: URL(string: "safapi-render://app/index.html")!))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.openLink = openLink
        context.coordinator.update(source: source, fontSize: fontSize)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.task?.cancel()
        view.stopLoading(); view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "safapiMarkdown")
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var view: WKWebView?
        var height: Binding<CGFloat>
        var failed: Binding<Bool>
        var openLink: (URL) -> Void
        var task: Task<Void, Never>?
        private var ready = false
        private var wantedSource = "", renderedSource: String?
        private var wantedFont: CGFloat = 14, renderedFont: CGFloat = 0
        init(height: Binding<CGFloat>, failed: Binding<Bool>, openLink: @escaping (URL) -> Void) { self.height = height; self.failed = failed; self.openLink = openLink }
        func update(source: String, fontSize: CGFloat) {
            wantedSource = source; wantedFont = fontSize
            schedule()
        }
        private func schedule() {
            guard ready, task == nil, renderedSource != wantedSource || renderedFont != wantedFont else { return }
            task = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                guard let self, let view = self.view, !Task.isCancelled else { return }
                let text = self.wantedSource, font = self.wantedFont
                let data = try? JSONSerialization.data(withJSONObject: ["source": String(text.prefix(200_001)), "fontSize": Double(font)])
                if let data {
                    let json = String(decoding: data, as: UTF8.self)
                    _ = try? await view.evaluateJavaScript("window.safapiRender(\(json))")
                    self.renderedSource = text; self.renderedFont = font
                }
                self.task = nil; self.schedule()
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true; schedule() }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            let url = action.request.url
            return url?.scheme == "safapi-render" && url?.host == "app" && url?.path == "/index.html" ? .allow : .cancel
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed.wrappedValue = true }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed.wrappedValue = true }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.scheme == "safapi-render",
                  let payload = message.body as? [String: Any], let kind = payload["kind"] as? String else { return }
            switch kind {
            case "height":
                guard let value = payload["height"] as? Double, value.isFinite, value > 0, value <= 1_000_000 else { return }
                let next = min(30_000, max(20, value)); if abs(height.wrappedValue - next) > 0.5 { height.wrappedValue = next }
            case "link":
                guard let raw = payload["url"] as? String, raw.utf8.count <= 4096, let url = URL(string: raw) else { return }
                let citation = ["safapi", "safari-pi"].contains(url.scheme ?? "") && url.host == "cite" && UUID(uuidString: String(url.path.dropFirst())) != nil && url.query == nil && url.fragment == nil
                if citation || SafariBrowserPolicy.publicWebURL(raw) != nil { openLink(url) }
            case "copy":
                guard let text = payload["text"] as? String, text.utf8.count <= 800_000,
                      let id = payload["id"] as? String, id.range(of: "^[0-9]{1,10}$", options: .regularExpression) != nil else { return }
                NSPasteboard.general.clearContents()
                if NSPasteboard.general.setString(text, forType: .string) { view?.evaluateJavaScript("window.safapiCopyResult('\(id)')") }
            default: break
            }
        }
    }
}

final class MarkdownAssets: NSObject, WKURLSchemeHandler {
    private let directory: URL?
    init(directory: URL? = nil) { self.directory = directory ?? Self.root; super.init() }
    private static let names: Set<String> = ["index.html", "style.css", "render.js", "math.js", "marked.umd.js", "katex.min.js", "katex.min.css"]
    private static let fonts: Set<String> = ["AMS-Regular", "Caligraphic-Bold", "Caligraphic-Regular", "Fraktur-Bold", "Fraktur-Regular", "Main-Bold", "Main-BoldItalic", "Main-Italic", "Main-Regular", "Math-BoldItalic", "Math-Italic", "SansSerif-Bold", "SansSerif-Italic", "SansSerif-Regular", "Script-Regular", "Size1-Regular", "Size2-Regular", "Size3-Regular", "Size4-Regular", "Typewriter-Regular"]
    private static let root: URL? = {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Markdown"), FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) { return bundled }
        var folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for _ in 0..<6 {
            let candidate = folder.appendingPathComponent("Resources/Markdown")
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("index.html").path) { return candidate }
            folder.deleteLastPathComponent()
        }
        return nil
    }()
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.scheme == "safapi-render", url.host == "app", url.query == nil,
              let name = url.path.removingPercentEncoding.map({ String($0.dropFirst()) }), let root = directory else { task.didFailWithError(CocoaError(.fileReadNoSuchFile)); return }
        let fontName = name.hasPrefix("fonts/KaTeX_") && name.hasSuffix(".woff2") ? String(name.dropFirst(12).dropLast(6)) : ""
        guard Self.names.contains(name) || Self.fonts.contains(fontName) else { task.didFailWithError(CocoaError(.fileReadNoPermission)); return }
        do {
            let data = try Data(contentsOf: root.appendingPathComponent(name))
            guard data.count <= 400_000 else { throw CocoaError(.fileReadTooLarge) }
            let mime = name.hasSuffix(".js") ? "application/javascript" : name.hasSuffix(".css") ? "text/css" : name.hasSuffix(".woff2") ? "font/woff2" : "text/html"
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: mime.hasPrefix("text/") || mime == "application/javascript" ? "utf-8" : nil))
            task.didReceive(data); task.didFinish()
        } catch { task.didFailWithError(CocoaError(.fileReadUnknown)) }
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
