import AppKit
import SafariPiCore
import SwiftUI
import WebKit

/// One local document and one vertical scroller. No nested per-answer WebViews.
/// Payloads and user actions carry the conversation generation, including A → B → A.
struct ChatTranscriptPayload: Encodable, Equatable {
    struct ProcessBlock: Encodable, Equatable {
        var title: String
        var text: String
    }
    struct Entry: Encodable, Equatable {
        var revision: Int = 0
        var id: String
        var role: String
        var severity: String?
        var text: String
        var attachments: [String]
        var markdown: String
        var hasText: Bool
        var isStreaming: Bool
        var modelName: String?
        var errorMessage: String?
        var totalTokens: Int
        var collapsed: Bool
        var isPreparedIntro: Bool
        var presentationTruncated: Bool
        var processBlocks: [ProcessBlock]
        var toolFailures: [String]
    }
    var scopeKey: String
    var fontSize: Double
    var fontFamily: String
    var language: String = "zh"
    var showProcessRecords: Bool
    var entries: [Entry]
    var emptyMessage: String? = nil
    var emptyWarning: String?
    var liveActivity: String? = nil
    var historyPage: Int
    var historyPageCount: Int

    @MainActor init(transcript: PiChatTranscript, scopeKey: String, fontSize: Double, fontFamily: InterfaceFontFamily,
         language: String = "zh", showProcessRecords: Bool, collapsed: Set<String>, emptyMessage: String? = nil, emptyWarning: String?, liveActivity: String? = nil, cache: TranscriptPresentationCache? = nil, page: Int = 0) {
        self.scopeKey = scopeKey
        self.fontSize = ChatTypography.clamp(fontSize)
        self.fontFamily = fontFamily.cssFontFamily
        self.language = language
        self.showProcessRecords = showProcessRecords
        self.emptyMessage = emptyMessage
        self.emptyWarning = emptyWarning
        self.liveActivity = liveActivity
        let allVisible = transcript.entries.filter { $0.isVisible(showDiagnostics: showProcessRecords) }
        historyPageCount = max(1, (allVisible.count + TranscriptTextBudget.maximumEntries - 1) / TranscriptTextBudget.maximumEntries)
        historyPage = min(max(0, page), historyPageCount - 1)
        self.scopeKey += "/page\(historyPage)"
        let end = max(0, allVisible.count - historyPage * TranscriptTextBudget.maximumEntries)
        let start = max(0, end - TranscriptTextBudget.maximumEntries)
        let visible = Array(allVisible[start..<end])
        let textLimit = min(200_000, TranscriptTextBudget.maximumBytes / max(1, visible.count))
        cache?.retain(Set(visible.map(\.id)))
        entries = visible.map { entry in
            if let cached = cache?.lookup(entry, diagnostics: showProcessRecords, collapsed: collapsed.contains(entry.id), textLimit: textLimit) { return cached }
            let role: String
            var severity: String?
            switch entry.role {
            case .user: role = "user"
            case .assistant: role = "assistant"
            case .notice(let value): role = "notice"; severity = value.rawValue
            }
            var budget = TranscriptTextBudget(remaining: textLimit)
            let model = entry.modelName.map { budget.take($0, limit: 128) }
            // Preserve meaningful failures first, then body/diagnostics within the same aggregate budget.
            let error = entry.errorMessage.map { budget.take($0, limit: min(4_000, textLimit / 3)) }
            var failureBudget = min(4_000, textLimit / 3)
            let failures = entry.toolFailures.prefix(16).compactMap { block -> String? in
                guard failureBudget > 0, case .toolCall(_, let name, _, let output, _, _, _) = block.kind else { return nil }
                let value = budget.take(name + (language == "en" ? " incomplete: " : " 未完成："), limit: min(256, failureBudget))
                failureBudget -= value.utf8.count
                let detail = budget.take(output, limit: min(720, failureBudget))
                failureBudget -= detail.utf8.count
                return value + detail
            }
            let hasUserText = entry.role == .user && !entry.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            var attachmentBudget = min(4_800, textLimit / 6)
            let attachments = entry.attachments.prefix(20).compactMap { attachment -> String? in
                if !showProcessRecords && hasUserText && attachment.kind == .pageBody && attachment.id.hasPrefix("body:") {
                    return nil
                }
                guard attachmentBudget > 0 else { budget.truncated = true; return nil }
                let value = budget.take(attachment.label, limit: min(720, attachmentBudget)); attachmentBudget -= value.utf8.count
                return value
            }
            var process: [ProcessBlock] = []
            if showProcessRecords {
                var processBudget = min(32_000, budget.remaining / 3)
                for block in entry.blocks.prefix(32) {
                    guard processBudget > 0 else { budget.truncated = true; break }
                    let title: String, parts: [String]
                    switch block.kind {
                    case .thinking(let text, _): title = language == "en" ? "Thinking" : "思考过程"; parts = [text]
                    case .toolCall(_, let name, let args, let output, let running, let failed, _):
                        let suffix = language == "en"
                            ? (running ? " running" : failed ? " failed" : " done")
                            : (running ? " 进行中" : failed ? " 未完成" : " 已完成")
                        title = String(name.prefix(128)) + suffix; parts = [args, "\n", output]
                    case .text: continue
                    }
                    let heading = budget.take(title, limit: min(384, processBudget)); processBudget -= heading.utf8.count
                    var text = ""
                    for part in parts {
                        let chunk = budget.take(part, limit: min(8_000, processBudget)); processBudget -= chunk.utf8.count; text += chunk
                    }
                    process.append(ProcessBlock(title: heading, text: text))
                }
                if entry.blocks.count > 32 { budget.truncated = true }
            }
            let plain = budget.plainText(entry)
            let hasText = !entry.text.isEmpty || entry.blocks.contains { if case .text(let value, _) = $0.kind { return !value.isEmpty }; return false }
            var value = Entry(id: entry.id, role: role, severity: severity, text: role == "assistant" ? "" : plain,
                         attachments: attachments, markdown: role == "assistant" ? plain : "",
                         hasText: hasText, isStreaming: entry.isStreaming, modelName: model,
                         errorMessage: error, totalTokens: showProcessRecords ? entry.usage?.totalTokens ?? 0 : 0,
                         collapsed: collapsed.contains(entry.id), isPreparedIntro: entry.preparationID != nil,
                         presentationTruncated: budget.truncated || entry.toolFailures.count > 16 || entry.attachments.count > 20,
                         processBlocks: process, toolFailures: failures)
            value.revision = cache?.nextRevision(for: value) ?? 0
            cache?.store(value, original: entry, diagnostics: showProcessRecords, collapsed: collapsed.contains(entry.id), textLimit: textLimit)
            return value
        }
    }
}

struct ChatTranscriptView: View {
    let payload: ChatTranscriptPayload
    let originals: [ChatEntry]
    let onLink: (URL) -> Void
    let onQuote: (ChatEntry) -> Void
    let onToggleCollapse: (String) -> Void
    @State private var failed = false
    var onHistoryPage: (Int) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
        if payload.historyPageCount > 1 {
            HStack {
                Button(payload.language == "en" ? "Older" : "较早记录") { onHistoryPage(payload.historyPage + 1) }.disabled(payload.historyPage + 1 >= payload.historyPageCount)
                Text(payload.language == "en"
                    ? "Page \(payload.historyPage + 1) / \(payload.historyPageCount) — full history remains copyable"
                    : "第 \(payload.historyPage + 1) / \(payload.historyPageCount) 段，完整消息可逐条复制").safapiFont(.small)
                Spacer()
                Button(payload.language == "en" ? "Newer" : "较近记录") { onHistoryPage(payload.historyPage - 1) }.disabled(payload.historyPage == 0)
                Button(payload.language == "en" ? "Latest" : "最近") { onHistoryPage(0) }.disabled(payload.historyPage == 0)
            }.padding(.horizontal, 10).padding(.vertical, 4)
        }
        if failed {
            // A single selectable native text view remains scrollable across turns if WebKit fails.
            let truncatedSuffix = payload.language == "en" ? "\nPartially shown here." : "\n此条仅展示部分内容。"
            TranscriptPlainText(text: payload.entries.map { ([$0.text, $0.markdown] + $0.toolFailures + [$0.errorMessage ?? ""]).filter { !$0.isEmpty }.joined(separator: "\n") + ($0.presentationTruncated ? truncatedSuffix : "") }.joined(separator: "\n\n"),
                                fontSize: CGFloat(payload.fontSize), fontFamily: payload.fontFamily)
        } else {
            TranscriptWebView(payload: payload, originals: originals, failed: $failed,
                              onLink: onLink, onQuote: onQuote, onToggleCollapse: onToggleCollapse)
        }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TranscriptPlainText: NSViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let fontFamily: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false; view.isSelectable = true; view.isRichText = false
        view.textContainerInset = NSSize(width: 12, height: 12)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let view = scroll.documentView as! NSTextView
        view.font = SafaPiFont.nsFont(size: fontSize, family: InterfaceFontFamily.allCases.first { $0.cssFontFamily == fontFamily } ?? .system)
        if view.string != text { view.string = text }
    }
}

private struct TranscriptWebView: NSViewRepresentable {
    let payload: ChatTranscriptPayload
    let originals: [ChatEntry]
    @Binding var failed: Bool
    let onLink: (URL) -> Void
    let onQuote: (ChatEntry) -> Void
    let onToggleCollapse: (String) -> Void
    private static let store = WKWebsiteDataStore.nonPersistent()

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.store
        config.setURLSchemeHandler(MarkdownAssets(), forURLScheme: "safapi-render")
        config.userContentController.add(context.coordinator, name: "safapiMarkdown")
        let view = WKWebView(frame: .zero, configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        view.setAccessibilityLabel(payload.language == "en" ? "Conversation transcript with text selection and turn jump rail" : "对话内容，可跨消息选择并使用右侧横条跳转")
        context.coordinator.view = view
        view.load(URLRequest(url: URL(string: "safapi-render://app/index.html")!))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let label = payload.language == "en" ? "Conversation transcript with text selection and turn jump rail" : "对话内容，可跨消息选择并使用右侧横条跳转"
        if view.accessibilityLabel() != label { view.setAccessibilityLabel(label) }
        context.coordinator.parent = self
        context.coordinator.schedule()
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.task?.cancel(); view.stopLoading(); view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "safapiMarkdown")
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: TranscriptWebView
        weak var view: WKWebView?
        var task: Task<Void, Never>?
        private var ready = false
        private var rendered: ChatTranscriptPayload?
        init(_ parent: TranscriptWebView) { self.parent = parent }
        func schedule() {
            guard ready, task == nil, rendered != parent.payload else { return }
            task = Task { @MainActor [weak self] in
                guard let self else { return }
                // Scope changes and newly appended messages render immediately; only in-place streaming deltas coalesce.
                let sameScope = self.rendered?.scopeKey == self.parent.payload.scopeKey
                let sameEntries = self.rendered?.entries.map(\.id) == self.parent.payload.entries.map(\.id)
                let sameActivity = self.rendered?.liveActivity == self.parent.payload.liveActivity
                if sameScope && sameEntries && sameActivity && self.parent.payload.entries.last?.isStreaming == true {
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                }
                guard let view = self.view, !Task.isCancelled else { return }
                let next = self.parent.payload
                do {
                    let data = try JSONEncoder().encode(ChatTranscriptUpdate(next, previous: self.rendered))
                    let value = try JSONSerialization.jsonObject(with: data)
                    _ = try await view.callAsyncJavaScript("window.safapiRenderTranscript(payload)",
                                                          arguments: ["payload": value], in: nil, contentWorld: .page)
                    self.rendered = next
                } catch { self.parent.failed = true }
                self.task = nil; self.schedule()
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true; schedule() }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.absoluteString == "safapi-render://app/index.html" ? .allow : .cancel
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { parent.failed = true }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { parent.failed = true }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.absoluteString == "safapi-render://app/index.html",
                  let p = message.body as? [String: Any],
                  p["scopeKey"] as? String == parent.payload.scopeKey,
                  let kind = p["kind"] as? String else { return }
            let entry = (p["entryId"] as? String).flatMap { id in parent.originals.first { $0.id == id } }
            switch kind {
            case "quote":
                if let entry, !entry.plainText.isEmpty { parent.onQuote(entry) }
            case "toggleCollapse":
                if let entry, (entry.role == .assistant || entry.role == .user) { parent.onToggleCollapse(entry.id) }
            case "link":
                guard let raw = p["url"] as? String, raw.utf8.count <= 4096, let url = URL(string: raw) else { return }
                let citation = ["safapi", "safari-pi"].contains(url.scheme ?? "") && url.host == "cite" && UUID(uuidString: String(url.path.dropFirst())) != nil && url.query == nil && url.fragment == nil
                if citation || SafariBrowserPolicy.publicWebURL(raw) != nil { parent.onLink(url) }
            case "copy":
                let text = TranscriptCopyPolicy.text(original: entry, supplied: p["text"] as? String)
                guard let text,
                      let id = p["id"] as? String, id.range(of: "^[0-9]{1,10}$", options: .regularExpression) != nil else { return }
                NSPasteboard.general.clearContents()
                if NSPasteboard.general.setString(text, forType: .string) { view?.evaluateJavaScript("window.safapiCopyResult('\(id)')") }
            default: break
            }
        }
    }
}
