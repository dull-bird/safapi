import Foundation
import SafariPiCore

/// Explicit diagnostic; touches only an existing Capture/Geo test page, never
/// whatever personal tab happens to be current. Does not invoke a model.
@MainActor
func runBrowserSelfTest() async -> Int32 {
    do {
        let bridge = AppleEventsSafariBridge()
        let snapshot = try await bridge.fetchWorkspaceSnapshot()
        let allowed = (ProcessInfo.processInfo.environment["SAFAPI_SELFTEST_URLS"] ?? "https://example.com/,https://example.org/")
            .split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let target = snapshot.windows.flatMap(\.tabs).first(where: { allowed.contains($0.url) }) else {
            throw SafariContextError.executionFailed("请先打开一个明确的 example.com 或自定义 SAFAPI_SELFTEST_URLS 测试页；不会读取其他个人网页")
        }
        var registry = SafariTabRegistry(); registry.update(from: snapshot)
        guard let tab = registry.tab(id: target.id) else { return 1 }
        let page = try await bridge.pageOperation(tab: tab, request: ["operation": "inspect"])
        guard let doc = page["documentId"] as? String,
              let blocks = page["blocks"] as? [[String: Any]], let block = blocks.first,
              let element = block["elementId"] as? String, let quote = block["text"] as? String else {
            throw SafariContextError.executionFailed("目标页没有可验证的文字段落")
        }
        let located = try await bridge.pageOperation(tab: tab, request: ["operation": "locate", "documentId": doc, "url": target.url, "elementId": element, "quote": quote])
        guard located["located"] as? Bool == true else { return 1 }
        var staleRejected = false
        do { _ = try await bridge.pageOperation(tab: tab, request: ["operation": "locate", "documentId": "stale-document", "url": target.url, "elementId": element, "quote": quote]) }
        catch { staleRejected = true }
        guard staleRejected else { return 1 }
        var filled = false
        if let field = (page["fields"] as? [[String: Any]])?.first(where: { ["SafaPi integration fixture", "SafariPi integration fixture"].contains($0["label"] as? String ?? "") }),
           let fieldId = field["elementId"] as? String, let old = field["value"] as? String {
            let result = try await bridge.pageOperation(tab: tab, request: ["operation": "fill", "documentId": doc, "url": target.url, "elementId": fieldId, "expectedValue": old, "value": "SafaPi verified draft"])
            filled = result["filled"] as? Bool == true && result["submitted"] as? Bool == false
            guard filled else { return 1 }
        }
        let report: [String: Any] = ["status": "ok", "target": target.url, "paragraphCount": blocks.count, "nativeAppleEventsRead": true, "exactLocate": true, "staleDocumentRejected": staleRejected, "fixtureDraftFilled": filled, "modelCalled": false]
        let bytes = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: bytes, as: UTF8.self))
        return 0
    } catch {
        fputs("Browser self-test blocked: \(error.localizedDescription)\n", stderr)
        return 1
    }
}
