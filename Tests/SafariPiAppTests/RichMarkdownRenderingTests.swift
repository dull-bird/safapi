import AppKit
import Foundation
import Testing
import WebKit
import SwiftUI
import SafariPiCore
@testable import SafariPiApp

@MainActor private final class RenderLoad: NSObject, WKNavigationDelegate {
    var pending: CheckedContinuation<Void, any Error>?
    func finish(_ error: (any Error)? = nil) {
        guard let p = pending else { return }; pending = nil
        if let error { p.resume(throwing: error) } else { p.resume() }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(error) }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == "safapi-render" ? .allow : .cancel
    }
}
@MainActor struct RichMarkdownRenderingTests {
    @Test func actualSwiftUITranscriptReceivesNonzeroViewportAndNativePayloadWithoutAnimationFrames() async throws {
        _ = NSApplication.shared
        var transcript = PiChatTranscript()
        transcript.appendLocalUserMessage(displayText: "Synthetic visible question")
        transcript.appendPreparedAssistant(text: "Synthetic answer", model: "synthetic", id: "answer")
        let payload = ChatTranscriptPayload(transcript: transcript, scopeKey: "synthetic/g1", fontSize: 14, fontFamily: .system,
            showProcessRecords: false, collapsed: [], emptyWarning: nil)
        let root = NSHostingView(rootView: ChatTranscriptView(payload: payload, originals: transcript.entries,
            onLink: { _ in }, onQuote: { _ in }, onToggleCollapse: { _ in }).frame(maxWidth: .infinity, maxHeight: .infinity))
        root.frame = NSRect(x: 0, y: 0, width: 420, height: 360)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 420, height: 360),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root
        defer { window.contentView = nil; window.close() }
        func firstWeb(_ node: NSView) -> WKWebView? {
            if let web = node as? WKWebView { return web }
            for child in node.subviews { if let web = firstWeb(child) { return web } }
            return nil
        }
        var result: [String: Any]?
        for _ in 0..<40 {
            root.layoutSubtreeIfNeeded()
            if let web = firstWeb(root), !web.isLoading {
                result = try? await web.evaluateJavaScript("({height:document.getElementById('content').clientHeight,entries:document.querySelectorAll('article.msg').length,mode:document.getElementById('content').classList.contains('transcript-scroller')})") as? [String: Any]
                if result?["entries"] as? Int == 2 { break }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(result?["entries"] as? Int == 2)
        #expect(result?["mode"] as? Bool == true)
        #expect((result?["height"] as? Double ?? 0) >= 300)
    }
    @Test func unifiedTranscriptPreservesSelectionScrollAndTurnNavigationInRealWebKit() async throws {
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Markdown")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(MarkdownAssets(directory: folder), forURLScheme: "safapi-render")
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 360), configuration: config)
        let loader = RenderLoad(); view.navigationDelegate = loader
        defer { view.stopLoading(); view.navigationDelegate = nil }
        let timeout = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            loader.finish(CocoaError(.fileReadUnknown))
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            loader.pending = continuation
            view.load(URLRequest(url: URL(string: "safapi-render://app/index.html")!))
        }
        let result = try await view.callAsyncJavaScript("""
            const el=document.getElementById('content');
            const entries=[];
            for(let i=0;i<20;i++){
              entries.push({id:'u'+i,role:'user',text:'QUESTION '+i});
              entries.push({id:'a'+i,role:'assistant',markdown:('ANSWER '+i+'\\n\\n').repeat(12),plainText:'ANSWER '+i,isStreaming:i===19});
            }
            const payload={scopeKey:'scope-a/g1',entries,fontSize:16,fontFamily:"'Songti SC', serif"};
            SafaPiMarkdown.renderTranscript(el,payload);
            const fullHeight=el.scrollHeight,viewport=el.clientHeight;
            const user=el.querySelector('[data-entry-id="u0"] .msg-user-text');
            const assistant=el.querySelector('[data-entry-id="a0"] .msg-body p');
            const range=document.createRange();range.setStart(user.firstChild,0);range.setEnd(assistant.firstChild,assistant.firstChild.length);
            const sel=getSelection();sel.removeAllRanges();sel.addRange(range);
            const selected=sel.toString();
            el.scrollTop=120; const before=el.scrollTop,old=el.querySelector('[data-entry-id="a0"]');
            entries.at(-1).markdown+='\\nNEW STREAMING TEXT';
            SafaPiMarkdown.renderTranscript(el,payload);
            const retained=sel.toString()===selected&&old===el.querySelector('[data-entry-id="a0"]');
            const stayed=el.scrollTop===before;
            // Selection within the updating answer is deferred until selection clears.
            sel.removeAllRanges();
            const stream=el.querySelector('[data-entry-id="a19"] .msg-body p');
            const r2=document.createRange();r2.selectNodeContents(stream);sel.addRange(r2);
            const selectedStream=sel.toString(),oldStream=el.querySelector('[data-entry-id="a19"]');
            entries.at(-1).markdown+='\\nDEFERRED UPDATE';
            SafaPiMarkdown.renderTranscript(el,payload);
            const streamRetained=sel.toString()===selectedStream&&oldStream===el.querySelector('[data-entry-id="a19"]');
            sel.removeAllRanges();
            document.dispatchEvent(new Event('selectionchange'));
            const deferredFlushed=el.textContent.includes('DEFERRED UPDATE');
            el.scrollTop=el.scrollHeight;
            const readerBottom=el.scrollTop;
            entries.at(-1).markdown+='\\n\\n'+Array(60).fill('APPENDED AFTER THE READER POSITION. Keep reading at your own pace.').join('\\n\\n');
            SafaPiMarkdown.renderTranscript(el,payload);
            const noBottomPull=Math.abs(el.scrollTop-readerBottom)<1&&el.scrollHeight-el.clientHeight-el.scrollTop>200;
            const firstTick=document.querySelector('.turn-tick');
            firstTick.click();
            const jumpHighlights=el.querySelector('[data-entry-id="u0"]').classList.contains('jump-highlight');
            const style=getComputedStyle(el.querySelector('[data-entry-id="a0"]'));
            return {fullHeight,viewport,retained,stayed,streamRetained,deferredFlushed,noBottomPull,jumpHighlights,
              turns:document.querySelectorAll('.turn-tick').length,
              crossTurn:selected.includes('QUESTION 0')&&selected.includes('ANSWER 0'),
              oneScroller:getComputedStyle(el).overflowY==='auto'&&getComputedStyle(document.body).overflowY==='hidden',
              background:style.backgroundColor,font:getComputedStyle(el).fontSize};
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        #expect((result?["fullHeight"] as? Double ?? 0) > 5_000)
        #expect(result?["viewport"] as? Int == 360)
        for key in ["retained", "stayed", "streamRetained", "deferredFlushed", "noBottomPull", "jumpHighlights", "crossTurn", "oneScroller"] {
            #expect(result?[key] as? Bool == true, Comment(rawValue: key))
        }
        #expect(result?["turns"] as? Int == 20)
        #expect(result?["font"] as? String == "16px")

        let actionCheck = try await view.callAsyncJavaScript("""
            const userActions=Array.from(document.querySelectorAll('[data-entry-id="u0"] .msg-actions button')).map(b=>b.textContent);
            const author=document.querySelector('[data-entry-id="a0"] .msg-author')?.textContent||'';
            SafaPiMarkdown.renderTranscript(document.getElementById('content'),{
              scopeKey:'scope-collapse/g1',
              entries:[{id:'u_col',role:'user',text:'Collapse me',collapsed:true,hasText:true},{id:'a_col',role:'assistant',markdown:'Done',plainText:'Done',isStreaming:false}],
              fontSize:14,fontFamily:'-apple-system'
            });
            const collapsedText=document.querySelector('[data-entry-id="u_col"] .msg-collapsed')?.textContent||'';
            return {userActions,author,collapsedText};
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        #expect(actionCheck?["userActions"] as? [String] == ["复制", "引用", "折叠"])
        #expect(actionCheck?["author"] as? String == "SafaPi")
        #expect(actionCheck?["collapsedText"] as? String == "消息已折叠")
    }
    @Test func actualWebKitLoadsBundledFontsAndLaysOutScrollableTablesAndMath() async throws {
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Markdown")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(MarkdownAssets(directory: folder), forURLScheme: "safapi-render")
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 100), configuration: config)
        let loader = RenderLoad(); view.navigationDelegate = loader
        defer { view.stopLoading(); view.navigationDelegate = nil }
        let timeout = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            loader.finish(CocoaError(.fileReadUnknown))
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            loader.pending = continuation
            view.load(URLRequest(url: URL(string: "safapi-render://app/index.html")!))
        }
        let columns = (1...10).map { "Column \($0)" }.joined(separator: "|")
        let formula = Array(repeating: "x^2", count: 40).joined(separator: "+")
        let fixture = "|\(columns)|\n|" + Array(repeating: "---", count: 10).joined(separator: "|") + "|\n|" + Array(repeating: "value", count: 10).joined(separator: "|") + "|\n\n$$" + formula + "$$"
        let result = try await view.callAsyncJavaScript("""
            SafaPiMarkdown.render(document.getElementById('content'),source,14);
            await Promise.all(Array.from(document.fonts).map(font=>font.load()));
            const table=document.querySelector('.table-wrap'), math=document.querySelector('.display-math');
            return {tables:document.querySelectorAll('table').length,math:document.querySelectorAll('.katex').length,
              errors:document.querySelectorAll('.math-error').length,
              fonts:Array.from(document.fonts).filter(f=>f.status==='loaded').length,
              tableScrolls:table.scrollWidth>table.clientWidth,mathScrolls:math.scrollWidth>math.clientWidth,
              width:document.querySelector('.katex').getBoundingClientRect().width};
            """, arguments: ["source": fixture], in: nil, contentWorld: .page) as? [String: Any]
        #expect(result?["tables"] as? Int == 1)
        #expect(result?["math"] as? Int == 1)
        #expect(result?["errors"] as? Int == 0)
        #expect(result?["fonts"] as? Int == 20)
        #expect(result?["tableScrolls"] as? Bool == true)
        #expect(result?["mathScrolls"] as? Bool == true)
        #expect((result?["width"] as? Double ?? 0) > 0)
    }
}
