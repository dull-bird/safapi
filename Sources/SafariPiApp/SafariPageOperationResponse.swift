import Foundation
import SafariPiCore

/// The page program always returns a JSON string or throws. Safari can instead return
/// an absent AppleEvent value while a document is being installed. Probe only document
/// metadata first; do not reinterpret arbitrary malformed JSON or script errors as loading.
enum SafariPageOperationResponse {
    /// Reusable precompiled JXA handler shared by AppleEventsSafariBridge (no per-call script compilation).
    static let handlerSource = """
    function runPageOperation(payloadJSON) {
      const req = JSON.parse(payloadJSON);
      const s = Application('Safari');
      if (!s.running()) throw new Error('Safari 未运行');
      const w = s.windows().find(w => w.id() === req.windowID);
      if (!w) throw new Error('目标窗口已关闭');
      const t = w.tabs()[req.tabIndex - 1];
      const expected = req.expectedURL;
      const readiness = 'JSON.stringify({url:location.href,readyState:document.readyState,hasBody:!!document.body})';
      const waiting = () => JSON.stringify({safapiReadiness:'navigation'});
      const matches = () => t && t.url() === expected;
      if (!matches()) return waiting();
      const parseObject = (raw, message) => {
        const kind = raw === undefined ? 'absent' : raw === null ? 'null' : typeof raw === 'string' ? (raw.length ? 'string' : 'empty') : typeof raw;
        const fail = () => { throw new Error(message + ' [' + kind + ']'); };
        if (typeof raw !== 'string' || !raw.trim()) fail();
        let value;
        try { value = JSON.parse(raw); } catch (_) { fail(); }
        if (!value || typeof value !== 'object' || Array.isArray(value)) fail();
        return value;
      };
      const rawState = s.doJavaScript(readiness, {in:t});
      const probeTargetMatches = matches();
      // An absent AppleEvent result means no document answered this metadata probe.
      // Exceptions (including permissions), null, empty/malformed strings still fail closed.
      if (rawState === undefined) return waiting();
      const state = parseObject(rawState, '页面就绪检查格式无效');
      if (typeof state.url !== 'string' || !['loading','interactive','complete'].includes(state.readyState) || typeof state.hasBody !== 'boolean') throw new Error('页面就绪检查格式无效 [invalid-fields]');
      if (!probeTargetMatches || state.url !== expected || !state.hasBody || (state.readyState === 'loading' && req.allowLoadingBody !== true)) return waiting();
      const result = s.doJavaScript(req.pageScript, {in:t});
      const operationTargetMatches = matches();
      // A malformed response is a hard error even when a concurrent navigation occurred.
      parseObject(result, '页面脚本返回格式无效，请重新读取。');
      if (!operationTargetMatches) return waiting();
      return result;
    }
    """

    /// Host-owned read-only allowlist; arbitrary request fields cannot relax other operations.
    static func allowsLoadingBody(for operation: String?) -> Bool {
        operation == "prepare_reading" || operation == "reading_status"
    }

    static func script(windowID: Int, tabIndex: Int, expectedURL: String, pageScript: String, operation: String? = nil) -> String {
        let payload: [String: Any] = [
            "windowID": windowID,
            "tabIndex": tabIndex,
            "expectedURL": expectedURL,
            "pageScript": pageScript,
            "allowLoadingBody": allowsLoadingBody(for: operation)
        ]
        let payloadJSON = String(decoding: try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
        return """
        (() => {
        \(handlerSource)
          return runPageOperation(\(AppleEventsSafariBridge.jsLiteral(payloadJSON)));
        })()
        """
    }

    static func parse(_ raw: String) throws -> [String: Any] {
        let object: [String: Any]
        do {
            guard let value = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
                throw SafariContextError.parseFailed("页面脚本未返回 JSON 对象。")
            }
            object = value
        } catch let error as SafariContextError {
            throw error
        } catch {
            // Never include the raw page result in a user-facing error or diagnostic.
            throw SafariContextError.parseFailed(raw.isEmpty ? "页面脚本返回了空结果，请重新读取。" : "页面脚本返回格式无效，请重新读取。")
        }
        if object["safapiReadiness"] as? String == "navigation" { throw SafariContextError.pageTransition }
        return object
    }
}
