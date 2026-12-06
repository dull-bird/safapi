import AppKit
import Combine
import Foundation
import OSAKit
import SafariPiCore

/// On-demand Safari bridge using native macOS AppleEvents via ONE precompiled typed JXA script.
/// Reusing a single compiled OSAScript with executeHandler inside autoreleasepool eliminates
/// macOS JavaScript OSA's ~2 MiB per-compilation memory leak across long browsing sessions.
@MainActor
final class AppleEventsSafariBridge: ObservableObject, SafariContextProvider {
    nonisolated let source: SafariContextSource = .appleEventsMetadataOnly

    @Published private(set) var latestSnapshot: SafariWorkspaceSnapshot?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var lastError: SafariContextError?

    /// Explicit user-triggered refresh of Safari window/tab titles and URLs (metadata only, no page body).
    func refreshNow() {
        guard !isLoading else { return }
        isLoading = true
        lastError = nil

        Task {
            do {
                let snapshot = try await fetchWorkspaceSnapshot()
                self.latestSnapshot = snapshot
                self.lastError = nil
            } catch let ctxError as SafariContextError {
                self.lastError = ctxError
            } catch {
                self.lastError = .executionFailed(error.localizedDescription)
            }
            self.isLoading = false
        }
    }

    func clearSnapshot() {
        latestSnapshot = nil
        lastError = nil
    }

    /// Explicit native scripting target only; never an AX-refusal/front-window fallback.
    nonisolated func setSafariWindowBounds(axRect: CGRect, nativeWindowID: Int) async -> Bool {
        let isRunning = await MainActor.run {
            !NSRunningApplication.runningApplications(withBundleIdentifier: SafariWindowTracker.safariBundleID).isEmpty
        }
        guard isRunning else { return false }

        var payload: [String: Any] = [
            "x": Int(axRect.origin.x.rounded()),
            "y": Int(axRect.origin.y.rounded()),
            "width": Int(axRect.size.width.rounded()),
            "height": Int(axRect.size.height.rounded())
        ]
        payload["preferredWindowID"] = nativeWindowID

        return await Task.detached(priority: .userInitiated) {
            (try? Self.callHandler("setWindowBounds", payload: payload)) == "ok"
        }.value
    }

    /// Switches Safari to a specific tab when user clicks it in the sidebar.
    func focusTab(windowId: Int, tabIndex: Int, expectedURL: String? = nil) async throws {
        var payload: [String: Any] = ["windowID": windowId, "tabIndex": tabIndex]
        if let expectedURL { payload["expectedURL"] = expectedURL }
        let result = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("focusTab", payload: payload)
        }.value
        guard result == "ok" else { throw SafariContextError.executionFailed("无法切换标签：\(result)") }
    }

    /// Lightweight metadata fetch for the frontmost/tracked Safari window's active tab only.
    nonisolated func fetchActiveTabMetadata(preferredWindowID: Int? = nil) async throws -> SafariTabMetadata {
        try await ensureSafariRunning()

        var payload: [String: Any] = [:]
        if let preferredWindowID { payload["preferredWindowID"] = preferredWindowID }

        let rawJSON = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("fetchActiveTab", payload: payload)
        }.value

        return try Self.decodeActiveTabMetadata(rawJSON)
    }

    nonisolated static func decodeActiveTabMetadata(_ rawJSON: String) throws -> SafariTabMetadata {
        guard let data = rawJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SafariContextError.parseFailed("活动标签返回格式无效")
        }
        if let errCode = obj["error"] as? String {
            if errCode == "not_running" {
                throw SafariContextError.safariNotRunning
            }
            if errCode == "no_tab" { throw SafariContextError.pageTransition }
            throw SafariContextError.executionFailed("未找到当前活动的 Safari 标签页。")
        }

        guard let wid = obj["windowId"] as? Int, wid > 0,
              let tabIndex = obj["tabIndex"] as? Int, tabIndex > 0 else {
            throw SafariContextError.parseFailed("活动标签缺少原生窗口或标签位置")
        }
        let title = (obj["title"] as? String) ?? ""
        let url = (obj["url"] as? String) ?? ""
        return SafariTabMetadata(
            id: "\(wid):\(tabIndex)",
            windowId: wid,
            tabIndex: tabIndex,
            title: title.isEmpty ? "(无标题)" : title,
            url: url,
            isActive: true
        )
    }

    /// Explicit user-triggered page content extraction via `safari.doJavaScript` (read-only).
    /// Requires Safari's "Allow JavaScript from Apple Events" developer toggle to be enabled.
    nonisolated func fetchPageContent(
        windowId: Int? = nil,
        tabIndex: Int? = nil,
        maxChars: Int = 12_000,
        expectedURL: String? = nil
    ) async throws -> SafariPageContent {
        if let expectedURL, CompanionPrivacy.looksLikePDFURL(expectedURL), let windowId, let tabIndex {
            let document = try await readBoundPublicPDF(windowID: windowId, tabIndex: tabIndex, expectedURL: expectedURL)
            return PublicPDFContext.pageContent(document, windowID: windowId, tabIndex: tabIndex, maxChars: maxChars)
        }
        try await ensureSafariRunning()

        var payload: [String: Any] = [:]
        if let windowId { payload["windowID"] = windowId }
        if let tabIndex { payload["tabIndex"] = tabIndex }
        if let expectedURL { payload["expectedURL"] = expectedURL }

        let rawJSON = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("fetchPageContent", payload: payload)
        }.value

        guard let data = rawJSON.data(using: .utf8) else {
            throw SafariContextError.parseFailed("UTF-8 编码异常")
        }

        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errCode = obj["error"] as? String {
            switch errCode {
            case "not_running":
                throw SafariContextError.safariNotRunning
            case "no_tab":
                throw SafariContextError.executionFailed("未找到目标 Safari 标签页。")
            case "non_web_page":
                throw SafariContextError.executionFailed("当前标签页不是普通网页（如起始页或空页面），无法提取正文。")
            case "navigation_changed":
                throw SafariContextError.pageTransition
            case "empty_js_result":
                throw SafariContextError.javascriptFromAppleEventsDisabled
            default:
                throw SafariContextError.executionFailed(errCode)
            }
        }

        return try SafariPageContentParser.parseJSON(data, maxChars: maxChars)
    }

    nonisolated func fetchWorkspaceSnapshot() async throws -> SafariWorkspaceSnapshot {
        try await fetchWorkspaceSnapshot(preferredWindowID: nil)
    }

    nonisolated func fetchWorkspaceSnapshot(preferredWindowID: Int?) async throws -> SafariWorkspaceSnapshot {
        try await ensureSafariRunning()

        var payload: [String: Any] = [:]
        if let preferredWindowID { payload["preferredWindowID"] = preferredWindowID }

        let rawJSON = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("fetchWorkspace", payload: payload)
        }.value

        return try Self.decodeWorkspaceMetadata(rawJSON)
    }

    nonisolated static func decodeWorkspaceMetadata(_ rawJSON: String) throws -> SafariWorkspaceSnapshot {
        guard let data = rawJSON.data(using: .utf8) else {
            throw SafariContextError.parseFailed("UTF-8 编码异常")
        }
        if let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if value["running"] as? Bool == false { throw SafariContextError.safariNotRunning }
            if value["error"] as? String == "no_tab" { throw SafariContextError.pageTransition }
        }
        return try SafariSnapshotParser.parseJSON(data, source: .appleEventsMetadataOnly)
    }

    /// Fixed bundled operations only. The model can never supply JavaScript.
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        if CompanionPrivacy.looksLikePDFURL(tab.url), let operation = request["operation"] as? String {
            if operation == "pdf_target_status" {
                try await verifyPublicPDFTarget(windowID: tab.windowId, tabIndex: tab.tabIndex, expectedURL: tab.url)
                return ["verified": true, "url": tab.url]
            }
            if ["prepare_reading", "inspect"].contains(operation) {
                let document = try await readBoundPublicPDF(windowID: tab.windowId, tabIndex: tab.tabIndex, expectedURL: tab.url)
                return PublicPDFContext.preparation(document)
            }
            if ["reading_cancel", "caption_cancel", "timeline_cancel", "timeline_suspend"].contains(operation) { return ["cancelled": true] }
        }
        let source = try Self.cachedPageScriptSource()
        let requestData = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
        let pageScript = source + "(" + String(decoding: requestData, as: UTF8.self) + ")"
        let payload: [String: Any] = [
            "windowID": tab.windowId,
            "tabIndex": tab.tabIndex,
            "expectedURL": tab.url,
            "pageScript": pageScript,
            "allowLoadingBody": SafariPageOperationResponse.allowsLoadingBody(for: request["operation"] as? String)
        ]
        let raw = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("runPageOperation", payload: payload)
        }.value
        return try SafariPageOperationResponse.parse(raw)
    }

    nonisolated private func verifyPublicPDFTarget(windowID: Int, tabIndex: Int, expectedURL: String) async throws {
        guard tabIndex > 0, let url = SafariBrowserPolicy.publicWebURL(expectedURL), url.scheme == "https" else { throw PublicPDFReader.Failure.unsupportedURL }
        try Task.checkCancellation()
        let payload: [String: Any] = ["windowID": windowID, "tabIndex": tabIndex, "expectedURL": expectedURL]
        let result = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("verifyPDFTarget", payload: payload)
        }.value
        try Task.checkCancellation()
        guard result == "pdf-target-ok" else { throw SafariContextError.executionFailed("PDF 标签未确认") }
    }

    nonisolated private func readBoundPublicPDF(windowID: Int, tabIndex: Int, expectedURL: String) async throws -> PublicPDFReader.Document {
        try await verifyPublicPDFTarget(windowID: windowID, tabIndex: tabIndex, expectedURL: expectedURL)
        guard let url = URL(string: expectedURL) else { throw PublicPDFReader.Failure.unsupportedURL }
        let document = try await PublicPDFReader().read(url: url)
        try await verifyPublicPDFTarget(windowID: windowID, tabIndex: tabIndex, expectedURL: expectedURL)
        return document
    }

    @discardableResult
    func openWebURL(_ raw: String, windowID: Int? = nil, newWindow: Bool = false) async throws -> SafariTabMetadata {
        guard SafariBrowserPolicy.publicWebURL(raw) != nil else {
            throw SafariContextError.executionFailed("仅支持不含凭据的公开 http(s) 网页")
        }
        var payload: [String: Any] = ["url": raw, "newWindow": newWindow]
        if let windowID { payload["windowID"] = windowID }
        let result = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("openWebURL", payload: payload)
        }.value
        guard let data = result.data(using: .utf8), let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let wid = value["windowId"] as? Int, let index = value["tabIndex"] as? Int else { throw SafariContextError.parseFailed("新标签元数据无效") }
        return SafariTabMetadata(id: "\(wid):\(index)", windowId: wid, tabIndex: index, title: value["title"] as? String ?? "", url: value["url"] as? String ?? raw, isActive: true)
    }

    @discardableResult
    func navigateTab(windowId: Int, tabIndex: Int, url raw: String, expectedURL: String? = nil) async throws -> SafariTabMetadata {
        guard SafariBrowserPolicy.publicWebURL(raw) != nil else {
            throw SafariContextError.executionFailed("仅支持不含凭据的公开 http(s) 网页")
        }
        var payload: [String: Any] = ["windowID": windowId, "tabIndex": tabIndex, "url": raw]
        if let expectedURL { payload["expectedURL"] = expectedURL }
        let result = try await Task.detached(priority: .userInitiated) {
            try Self.callHandler("navigateTab", payload: payload)
        }.value
        guard let data = result.data(using: .utf8), let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let wid = value["windowId"] as? Int, let index = value["tabIndex"] as? Int else {
            throw SafariContextError.parseFailed("跳转后标签元数据无效")
        }
        return SafariTabMetadata(id: "\(wid):\(index)", windowId: wid, tabIndex: index, title: value["title"] as? String ?? "", url: value["url"] as? String ?? raw, isActive: true)
    }

    nonisolated static func jsLiteral(_ value: String) -> String {
        let bytes = try! JSONSerialization.data(withJSONObject: [value])
        let array = String(decoding: bytes, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }

    private nonisolated func ensureSafariRunning() async throws {
        let isRunning = await MainActor.run {
            !NSRunningApplication.runningApplications(withBundleIdentifier: SafariWindowTracker.safariBundleID).isEmpty
        }
        guard isRunning else {
            throw SafariContextError.safariNotRunning
        }
    }

    // MARK: - Single Precompiled JXA Handler Module (Zero Per-Call Script Leak)

    private nonisolated static let osaLock = NSLock()
    private nonisolated(unsafe) static var cachedCompiledScript: OSAScript?
    private nonisolated(unsafe) static var cachedPageSource: (path: String, modified: Date?, content: String)?

    private nonisolated static func cachedPageScriptSource() throws -> String {
        guard let path = PiRpcClient.resourcePath("safari-page.js") else {
            throw SafariContextError.executionFailed("缺少 safari-page.js，请重新打包")
        }
        osaLock.lock()
        defer { osaLock.unlock() }
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        if let existing = cachedPageSource, existing.path == path, existing.modified == mtime {
            return existing.content
        }
        let content = try String(contentsOfFile: path, encoding: .utf8)
        cachedPageSource = (path, mtime, content)
        return content
    }

    /// Single static JXA module compiled once per process; all runtime calls dispatch to typed handlers.
    nonisolated static let bridgeModuleSource: String = """
    function rethrowNativePermissionError(error) {
      if ((error && error.errorNumber === -1743) || String(error).indexOf('-1743') !== -1) {
        throw new Error('Safari Automation denied (-1743)');
      }
    }

    function orderedSafariWindows(safari, preferredId, requireCurrent) {
      const wins = safari.windows();
      const entries = [];
      for (let i = 0; i < wins.length; i++) {
        const w = wins[i];
        let wid = null, idx = null, visible = true, miniaturized = false;
        try { const index = w.index(); idx = Number.isInteger(index) && index > 0 ? index : null; }
        catch (e) { rethrowNativePermissionError(e); }
        try { visible = w.visible() !== false; } catch (e) { rethrowNativePermissionError(e); }
        try { miniaturized = w.miniaturized() === true; } catch (e) { rethrowNativePermissionError(e); }
        // Keep unreadable candidates until AFTER current-window selection.
        // Filtering A first would incorrectly promote readable B to current.
        try { wid = w.id(); } catch (e) { rethrowNativePermissionError(e); }
        let tabs = null;
        try { tabs = w.tabs(); } catch (e) { rethrowNativePermissionError(e); }
        entries.push({ w, wid, idx, visible, miniaturized, tabs, order: i });
      }
      entries.sort((a, b) => {
        const aPref = preferredId !== null && a.wid === preferredId && a.visible && !a.miniaturized ? 0 : 1;
        const bPref = preferredId !== null && b.wid === preferredId && b.visible && !b.miniaturized ? 0 : 1;
        if (aPref !== bPref) return aPref - bPref;
        const aVis = a.visible && !a.miniaturized ? 0 : 1;
        const bVis = b.visible && !b.miniaturized ? 0 : 1;
        if (aVis !== bVis) return aVis - bVis;
        if (a.idx !== b.idx) return a.idx - b.idx;
        return a.order - b.order;
      });
      const readable = entries.filter(e => Number.isInteger(e.wid) && e.wid > 0 && e.tabs && e.tabs.length > 0);
      if (preferredId !== null) return readable.filter(e => e.wid === preferredId && e.visible && !e.miniaturized);
      if (requireCurrent) return entries.filter(e => e.visible && !e.miniaturized).slice(0, 1);
      return readable;
    }

    function readNativeCurrentWindow(safari, preferredId) {
      const entry = orderedSafariWindows(safari, preferredId, true)[0];
      if (!entry || !Number.isInteger(entry.idx) || entry.idx < 1 || !Number.isInteger(entry.wid)
          || entry.wid <= 0 || !entry.tabs || entry.tabs.length === 0) return null;
      try {
        const tab = entry.w.currentTab();
        if (!tab) return null;
        const idx = tab.index(), url = tab.url();
        if (!Number.isInteger(idx) || idx < 1 || idx > entry.tabs.length || typeof url !== 'string') return null;
        let title = '';
        try { title = tab.name() || ''; } catch (e) { rethrowNativePermissionError(e); }
        entry.active = { tabIndex: idx, title, url };
        return entry;
      } catch (e) { rethrowNativePermissionError(e); return null; }
    }

    function setWindowBounds(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const safari = Application('Safari');
      if (!safari.running()) return 'not_running';
      const preferred = typeof req.preferredWindowID === 'number' ? req.preferredWindowID : null;
      if (!Number.isInteger(preferred) || preferred <= 0) return 'target_required';
      const entries = orderedSafariWindows(safari, preferred);
      if (entries.length === 0) return 'no_window';
      entries[0].w.bounds = { x: req.x, y: req.y, width: req.width, height: req.height };
      return 'ok';
    }

    function focusTab(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const safari = Application('Safari');
      if (!safari.running()) return 'not_running';
      const wins = safari.windows();
      for (let i = 0; i < wins.length; i++) {
        const w = wins[i];
        let wid = null;
        try { wid = w.id(); } catch (e) { continue; }
        if (!Number.isInteger(wid) || wid <= 0) continue;
        if (wid === req.windowID) {
          const tabs = w.tabs();
          if (req.tabIndex >= 1 && req.tabIndex <= tabs.length) {
            if (typeof req.expectedURL === 'string' && tabs[req.tabIndex - 1].url() !== req.expectedURL) {
              throw new Error('标签位置已变化，请重新读取');
            }
            w.currentTab = tabs[req.tabIndex - 1];
            w.index = 1;
            safari.activate();
            return 'ok';
          }
        }
      }
      return 'not_found';
    }

    function fetchActiveTab(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const safari = Application('Safari');
      if (!safari.running()) return JSON.stringify({ error: 'not_running' });
      const preferred = typeof req.preferredWindowID === 'number' ? req.preferredWindowID : null;
      const current = readNativeCurrentWindow(safari, preferred);
      if (!current) return JSON.stringify({ error: 'no_tab' });
      return JSON.stringify({ windowId: current.wid, tabIndex: current.active.tabIndex,
        title: current.active.title, url: current.active.url });
    }

    function fetchWorkspace(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const safari = Application('Safari');
      if (!safari.running()) return JSON.stringify({ running: false, windows: [] });
      const preferred = typeof req.preferredWindowID === 'number' ? req.preferredWindowID : null;
      const current = readNativeCurrentWindow(safari, preferred);
      if (!current) return JSON.stringify({ error: 'no_tab', running: true, windows: [] });
      const inventory = orderedSafariWindows(safari, preferred);
      const entries = [current].concat(inventory.filter(e => e.wid !== current.wid));
      const out = [];
      for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        const w = entry.w;
        const tabs = entry.tabs;
        let activeIdx = i === 0 ? current.active.tabIndex : null;
        if (i !== 0) { try { activeIdx = w.currentTab().index(); } catch (e) {} }
        const tabItems = [];
        for (let j = 0; j < tabs.length; j++) {
          const t = tabs[j];
          let idx = j + 1, title = '', url = '';
          try { idx = t.index(); } catch (e) {}
          try { title = t.name() || ''; } catch (e) {}
          try { url = t.url() || ''; } catch (e) {}
          tabItems.push({ index: idx, title, url });
        }
        if (i === 0 && !tabItems.some(t => t.index === current.active.tabIndex && t.url === current.active.url)) {
          return JSON.stringify({ error: 'no_tab', running: true, windows: [] });
        }
        let wname = 'Safari';
        try { wname = w.name() || 'Safari'; } catch (e) {}
        out.push({ id: entry.wid, name: wname, activeTabIndex: activeIdx, tabs: tabItems });
      }
      return JSON.stringify({ running: true, windows: out });
    }

    function fetchPageContent(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const safari = Application('Safari');
      if (!safari.running()) return JSON.stringify({ error: 'not_running' });
      const wantedWindowId = typeof req.windowID === 'number' ? req.windowID : null;
      const wantedTabIndex = typeof req.tabIndex === 'number' ? req.tabIndex : null;
      const entries = orderedSafariWindows(safari, wantedWindowId);
      let targetWinId = 1, targetTab = null, targetTabIndex = 1;
      for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        if (wantedWindowId !== null && entry.wid !== wantedWindowId) continue;
        const tabs = entry.tabs;
        if (wantedTabIndex !== null) {
          if (wantedTabIndex >= 1 && wantedTabIndex <= tabs.length) {
            targetWinId = entry.wid; targetTab = tabs[wantedTabIndex - 1]; targetTabIndex = wantedTabIndex; break;
          }
        } else {
          try {
            const ct = entry.w.currentTab();
            if (ct) {
              targetWinId = entry.wid; targetTab = ct;
              try { targetTabIndex = ct.index(); } catch (e) { targetTabIndex = 1; }
              break;
            }
          } catch (e) {}
        }
      }
      if (!targetTab) return JSON.stringify({ error: 'no_tab' });
      let tabTitle = '', tabUrl = '';
      try { tabTitle = targetTab.name() || ''; } catch (e) {}
      try { tabUrl = targetTab.url() || ''; } catch (e) {}
      if (typeof req.expectedURL === 'string' && tabUrl !== req.expectedURL) return JSON.stringify({ error: 'navigation_changed' });
      if (!tabUrl || tabUrl.startsWith('favorites://') || tabUrl.startsWith('topsites://')) return JSON.stringify({ error: 'non_web_page' });
      const pageScript = "(function(){const sel=(window.getSelection&&window.getSelection().toString())||'';const mainEl=document.querySelector('article, main, [role=\\\"main\\\"]');const mainText=(mainEl&&mainEl.innerText)?mainEl.innerText.trim():'';const bodyText=(document.body&&document.body.innerText)?document.body.innerText.trim():'';const chosen=mainText.length>=200?mainText:bodyText;return JSON.stringify({title:document.title||'',url:location.href||'',selection:sel,bodyText:chosen});})();";
      const extractedRaw = safari.doJavaScript(pageScript, { in: targetTab });
      if (!extractedRaw) return JSON.stringify({ error: 'empty_js_result' });
      const parsed = JSON.parse(extractedRaw);
      if (typeof req.expectedURL === 'string' && (targetTab.url() !== req.expectedURL || parsed.url !== req.expectedURL)) return JSON.stringify({ error: 'navigation_changed' });
      return JSON.stringify({
        windowId: targetWinId,
        tabIndex: targetTabIndex,
        title: parsed.title || tabTitle,
        url: parsed.url || tabUrl,
        selection: parsed.selection || '',
        bodyText: parsed.bodyText || ''
      });
    }

    function verifyPDFTarget(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const s = Application('Safari');
      if (!s.running()) throw new Error('Safari 未运行');
      const w = s.windows().find(w => w.id() === req.windowID);
      const t = w && w.tabs()[req.tabIndex - 1];
      if (!t || t.url() !== req.expectedURL) throw new Error('PDF 标签已变化，请重新读取');
      return 'pdf-target-ok';
    }

    function openWebURL(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const s = Application('Safari');
      if (!s.running()) throw new Error('请先打开 Safari');
      let w, t;
      if (req.newWindow === true) {
        s.documents.push(s.Document({ url: req.url }));
        w = s.windows()[0];
        t = w.currentTab();
      } else {
        const wid = typeof req.windowID === 'number' ? req.windowID : null;
        const entries = orderedSafariWindows(s, wid);
        if (wid !== null) {
          const matched = entries.find(e => e.wid === wid);
          w = matched ? matched.w : (entries.length ? entries[0].w : null);
        } else {
          w = entries.length ? entries[0].w : null;
        }
        if (!w) {
          s.documents.push(s.Document({ url: req.url }));
          w = s.windows()[0];
          t = w.currentTab();
        } else {
          t = s.Tab({ url: req.url });
          w.tabs.push(t);
          w.currentTab = t;
        }
      }
      s.activate();
      return JSON.stringify({ windowId: w.id(), tabIndex: t.index(), title: t.name() || '', url: t.url() || req.url });
    }

    function navigateTab(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const s = Application('Safari');
      if (!s.running()) throw new Error('请先打开 Safari');
      const entries = orderedSafariWindows(s, typeof req.windowID === 'number' ? req.windowID : null);
      const entry = entries.find(e => e.wid === req.windowID);
      if (!entry) throw new Error('目标窗口已关闭');
      const t = entry.tabs[req.tabIndex - 1];
      if (!t) throw new Error('目标标签不存在');
      if (typeof req.expectedURL === 'string' && t.url() !== req.expectedURL) throw new Error('页面地址已变化，请刷新后再试');
      t.url = req.url;
      entry.w.currentTab = t;
      return JSON.stringify({ windowId: entry.wid, tabIndex: t.index(), title: t.name() || '', url: t.url() || req.url });
    }

    \(SafariPageOperationResponse.handlerSource)
    """

    private nonisolated static func compiledBridgeScript() throws -> OSAScript {
        if let existing = cachedCompiledScript { return existing }
        guard let language = OSALanguage(forName: "JavaScript") else {
            throw SafariContextError.executionFailed("系统未提供 JavaScript OSA 语言支持")
        }
        let script = OSAScript(source: bridgeModuleSource, language: language)
        var compileErr: NSDictionary?
        guard script.compileAndReturnError(&compileErr) else {
            let msg = (compileErr?[OSAScriptErrorMessage] as? String) ?? "无法编译 Safari 桥接脚本"
            throw SafariContextError.executionFailed(msg)
        }
        cachedCompiledScript = script
        return script
    }

    private nonisolated static func mapOSAError(_ errorDict: NSDictionary) -> SafariContextError {
        let errNum = (errorDict[OSAScriptErrorNumber] as? Int) ?? 0
        let errMsg = (errorDict[OSAScriptErrorMessage] as? String) ?? "未知 AppleEvents 错误"
        if errNum == -1743 {
            return .automationDenied
        }
        let lower = errMsg.lowercased()
        if lower.contains("allow javascript from apple events")
            || lower.contains("javascript from apple events")
            || errMsg.contains("允许来自 Apple 事件的 JavaScript")
            || errMsg.contains("Apple 事件") {
            return .javascriptFromAppleEventsDisabled
        }
        return .executionFailed("(\(errNum)) \(errMsg)")
    }

    private nonisolated static func callHandler(_ name: String, payload: [String: Any]) throws -> String {
        osaLock.lock()
        defer { osaLock.unlock() }
        return try autoreleasepool {
            let script = try compiledBridgeScript()
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let json = String(decoding: data, as: UTF8.self)
            var errorDict: NSDictionary?
            let descriptor = script.executeHandler(withName: name, arguments: [json], error: &errorDict)
            if let errorDict {
                throw mapOSAError(errorDict)
            }
            return descriptor?.stringValue ?? ""
        }
    }
}
