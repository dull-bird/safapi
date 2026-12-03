import Foundation
import JavaScriptCore
import OSAKit
import Testing
import SafariPiCore
@testable import SafariPiApp

struct SafariPageOperationResponseTests {
    private let url = "https://www.google.com/search?q=NASA+lift"
    private func evaluate(state: String, body: String = #"'{"url":"https://www.google.com/search?q=NASA+lift","blocks":[{"text":"bounded fixture"}]}'"#, navigation: String = "", operation: String? = nil) throws -> (JSContext, String) {
        let context = try #require(JSContext())
        context.evaluateScript("""
        var calls = 0, urlReads = 0;
        var target = {url: function() { urlReads++; \(navigation); return '\(url)'; }};
        var safari = {
          running: function() { return true; },
          windows: function() { return [{id:function(){return 7;},tabs:function(){return [null,target];}}]; },
          doJavaScript: function(source, options) {
            if (options.in !== target) throw new Error('wrong target');
            calls++;
            if (calls === 1) {
              if (source !== 'JSON.stringify({url:location.href,readyState:document.readyState,hasBody:!!document.body})') throw new Error('not fixed metadata');
              // Execute the real metadata expression without allowing any page text read.
              var location = {href:'\(url)'};
              var document = {readyState:'complete',body:{get innerText(){throw new Error('body text read');}}};
              if (JSON.parse(eval(source)).url !== '\(url)') throw new Error('wrong document');
              return \(state);
            }
            if (source !== 'fixed-audited-program') throw new Error('wrong page program');
            return \(body);
          }
        };
        function Application(name) { if (name !== 'Safari') throw new Error('wrong app'); return safari; }
        """)
        let script = SafariPageOperationResponse.script(windowID: 7, tabIndex: 2, expectedURL: url, pageScript: "fixed-audited-program", operation: operation)
        let result = context.evaluateScript(script)
        return (context, result?.isUndefined == false ? result?.toString() ?? "" : "")
    }
    private func state(_ readiness: String = "complete", body: Bool = true, url: String? = nil) -> String {
        let object: [String: Any] = ["url": url ?? self.url, "readyState": readiness, "hasBody": body]
        return AppleEventsSafariBridge.jsLiteral(String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self))
    }
    @Test func loadingMissingBodyAndAbsentMetadataNeverRunThePageProgram() throws {
        for value in [state("loading"), state("interactive", body: false), "undefined"] {
            let (context, raw) = try evaluate(state: value)
            #expect(context.exception == nil)
            #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
            #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(raw) }
        }
    }
    @Test func loadingBodyRunsOnlyAuditedReadingPreparationAndValidation() throws {
        for operation in ["prepare_reading", "reading_status"] {
            let (context, raw) = try evaluate(state: state("loading"), operation: operation)
            #expect(context.exception == nil)
            #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 2)
            let object = try SafariPageOperationResponse.parse(raw)
            #expect(!(object["blocks"] as? [[String: Any]] ?? []).isEmpty)
        }
        for operation in ["inspect", "locate", "fields_set", "selection_take", "playback_status", "arbitrary"] {
            #expect(!SafariPageOperationResponse.allowsLoadingBody(for: operation))
            let (context, raw) = try evaluate(state: state("loading"), operation: operation)
            #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
            #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(raw) }
        }
        #expect(!SafariPageOperationResponse.allowsLoadingBody(for: nil))
    }
    @Test func loadingReadPolicyPreservesMissingBodyURLAndHardFailureChecks() throws {
        for operation in ["prepare_reading", "reading_status"] {
            for value in [state("loading", body: false), state("loading", url: "https://example.com/other"), "undefined"] {
                let (context, raw) = try evaluate(state: value, operation: operation)
                #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
                #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(raw) }
            }
            for navigation in ["if(urlReads === 2) return 'https://example.com/other'", "if(urlReads === 3) return 'https://example.com/other'"] {
                let (_, raw) = try evaluate(state: state("loading"), navigation: navigation, operation: operation)
                #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(raw) }
            }
            for value in ["null", "'{}'", "'invalid'", "(function(){throw new Error('Automation denied -1743');})()"] {
                let (context, _) = try evaluate(state: value, operation: operation)
                #expect(context.exception != nil)
                #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
            }
            let (malformed, _) = try evaluate(state: state("loading"), body: "'private-raw-fixture'", operation: operation)
            #expect(malformed.exception?.toString()?.contains("页面脚本返回格式无效") == true)
            #expect(malformed.exception?.toString()?.contains("private-raw-fixture") == false)
        }
    }
    @Test func targetAndDocumentURLAreVerifiedBeforeAnyBodyRead() throws {
        let (before, rawBefore) = try evaluate(state: state(), navigation: "return 'https://example.com/other'")
        #expect(before.objectForKeyedSubscript("calls")?.toInt32() == 0)
        #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(rawBefore) }
        let (document, rawDocument) = try evaluate(state: state(url: "about:blank"))
        #expect(document.objectForKeyedSubscript("calls")?.toInt32() == 1)
        #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(rawDocument) }
        let (after, rawAfter) = try evaluate(state: state(), navigation: "if(urlReads === 2) return 'https://example.com/other'")
        #expect(after.objectForKeyedSubscript("calls")?.toInt32() == 1)
        #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(rawAfter) }
    }
    @Test func readyDocumentReadsExactlyOnceAndStillChecksTargetAfterwards() throws {
        let (context, raw) = try evaluate(state: state())
        #expect(context.exception == nil)
        #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 2)
        let page = try SafariPageOperationResponse.parse(raw)
        #expect(page["url"] as? String == url)
        let (changed, old) = try evaluate(state: state(), navigation: "if(urlReads === 3) return 'https://example.com/other'")
        #expect(changed.objectForKeyedSubscript("calls")?.toInt32() == 2)
        #expect(throws: SafariContextError.pageTransition) { try SafariPageOperationResponse.parse(old) }
    }
    @Test func unknownMetadataAndPermissionErrorsAreNotReclassifiedAsNavigation() throws {
        for bad in ["null", "''", "'undefined'", "'bad json'", "'{}'", state("unknown")] {
            let (context, _) = try evaluate(state: bad)
            #expect(context.exception != nil)
            #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
        }
        let (context, _) = try evaluate(state: "(function(){throw new Error('Automation denied -1743');})()")
        #expect(context.exception?.toString()?.contains("Automation denied") == true)
        #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
    }
    @Test func malformedProgramResponsesFailClosedWithoutRawContentOrAutomaticRetry() throws {
        for raw in ["", "undefined", "null", "[]", "private-raw-fixture-not-for-error"] {
            do { _ = try SafariPageOperationResponse.parse(raw); Issue.record("accepted invalid page response") }
            catch let error as SafariContextError {
                #expect(error != .pageTransition)
                #expect(!error.localizedDescription.contains("private-raw-fixture"))
            }
        }
        let (context, _) = try evaluate(state: state(), body: "undefined")
        #expect(context.exception?.toString()?.contains("页面脚本返回格式无效") == true)
        #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 2)
    }
    @Test func invalidMetadataFieldsHaveFixedTypeDiagnosticsIncludingDuringNavigation() throws {
        for value in ["'{}'", state("unknown")] {
            for navigation in ["", "if(urlReads === 2) return 'https://example.com/other'"] {
                let (context, _) = try evaluate(state: value, navigation: navigation)
                #expect(context.exception?.toString()?.contains("页面就绪检查格式无效 [invalid-fields]") == true)
                #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
            }
        }
    }
    @Test func malformedRepliesStayHardErrorsEvenWhenTheNativeURLAlsoChanges() throws {
        for bad in ["null", "''", "'undefined'", "'bad-private-fixture'", "'{}'"] {
            let (context, _) = try evaluate(state: bad, navigation: "if(urlReads === 2) return 'https://example.com/other'")
            #expect(context.exception?.toString()?.contains("页面就绪检查格式无效") == true)
            #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 1)
            #expect(context.exception?.toString()?.contains("private-fixture") == false)
        }
        for bad in ["undefined", "null", "''", "'bad-private-fixture'", "'[]'"] {
            let (context, _) = try evaluate(state: state(), body: bad, navigation: "if(urlReads === 3) return 'https://example.com/other'")
            #expect(context.exception?.toString()?.contains("页面脚本返回格式无效") == true)
            #expect(context.objectForKeyedSubscript("calls")?.toInt32() == 2)
            #expect(context.exception?.toString()?.contains("private-fixture") == false)
        }
    }

    @Test func precompiledBridgeModuleSelectsPreferredAndFrontmostVisibleWindowAcrossMultipleWindows() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        var createdDocs = 0, pushedTabs = 0;
        var win1 = {
          id: () => 101, index: () => 2, visible: () => true, miniaturized: () => false, name: () => 'Old Window',
          tabs: () => [{ index: () => 1, name: () => 'Old Tab', url: () => 'https://example.org/old' }],
          currentTab: () => ({ index: () => 1, name: () => 'Old Tab', url: () => 'https://example.org/old' })
        };
        var win2Tabs = [{ index: () => 1, name: () => 'Active Tab', url: () => 'https://example.org/active' }];
        var win2 = {
          id: () => 202, index: () => 1, visible: () => true, miniaturized: () => false, name: () => 'Front Window',
          tabs: () => win2Tabs,
          currentTab: () => win2Tabs[win2Tabs.length - 1]
        };
        win2.tabs.push = function(t) { pushedTabs++; win2Tabs.push(t); };
        var minimizedWin = {
          id: () => 303, index: () => 0, visible: () => true, miniaturized: () => true, name: () => 'Minimized',
          tabs: () => [{ index: () => 1, name: () => 'Min Tab', url: () => 'https://example.org/min' }],
          currentTab: () => ({ index: () => 1, name: () => 'Min Tab', url: () => 'https://example.org/min' })
        };
        var safari = {
          running: () => true,
          activate: () => {},
          windows: () => [minimizedWin, win1, win2],
          documents: { push: () => { createdDocs++; } },
          Document: (o) => o,
          Tab: (o) => ({ index: () => win2Tabs.length + 1, name: () => 'New Tab', url: () => o.url })
        };
        function Application(name) { if (name !== 'Safari') throw new Error('wrong app'); return safari; }
        """)
        context.evaluateScript(AppleEventsSafariBridge.bridgeModuleSource)
        #expect(context.exception == nil)

        // Without preferredWindowID: ignores minimized window (index 0) and picks visible z-order frontmost win2 (index 1) over win1 (index 2).
        let activeAuto = try #require(context.evaluateScript(#"fetchActiveTab('{}')"#)?.toString())
        let autoObj = try #require(try JSONSerialization.jsonObject(with: Data(activeAuto.utf8)) as? [String: Any])
        #expect(autoObj["windowId"] as? Int == 202)
        #expect(autoObj["url"] as? String == "https://example.org/active")

        // With explicit preferredWindowID=101: picks win1 directly even though win2 has smaller z-order index.
        let activePref = try #require(context.evaluateScript(#"fetchActiveTab('{"preferredWindowID":101}')"#)?.toString())
        let prefObj = try #require(try JSONSerialization.jsonObject(with: Data(activePref.utf8)) as? [String: Any])
        #expect(prefObj["windowId"] as? Int == 101)

        // An explicit native target is a requirement, never permission to read B.
        for preferred in [999, 303] {
            let raw = try #require(context.evaluateScript("fetchActiveTab('{\"preferredWindowID\":\(preferred)}')")?.toString())
            let obj = try #require(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            #expect(obj["error"] as? String == "no_tab")
        }
        context.evaluateScript("win1.id = () => { throw new Error('unavailable'); };")
        let fabricated = try #require(context.evaluateScript(#"fetchActiveTab('{"preferredWindowID":2}')"#)?.toString())
        #expect(fabricated.contains("no_tab"))
        context.evaluateScript("win1.id = () => 101;")
        #expect(context.evaluateScript(#"setWindowBounds('{"x":1,"y":2,"width":800,"height":600}')"#)?.toString() == "target_required")
        #expect(context.evaluateScript(#"setWindowBounds('{"preferredWindowID":999,"x":1,"y":2,"width":800,"height":600}')"#)?.toString() == "no_window")
        #expect(context.evaluateScript("win1.bounds === undefined && win2.bounds === undefined")?.toBool() == true)

        // A current-window failure is not permission to promote readable win1.
        for field in ["id", "tabs", "currentTab", "index"] {
            context.evaluateScript("var savedCurrentMethod = win2.\(field); win2.\(field) = () => { throw new Error('unreadable current'); };")
            let activeRaw = try #require(context.evaluateScript("fetchActiveTab('{}')")?.toString())
            let activeObj = try #require(try JSONSerialization.jsonObject(with: Data(activeRaw.utf8)) as? [String: Any])
            #expect(activeObj["error"] as? String == "no_tab")
            // This is the same typed decoder used before metadata commit and
            // selection_take. An unchanged locked-A stamp cannot admit B.
            var registry = SafariTabRegistry()
            let a = SafariTabMetadata(id: "202:1", windowId: 202, tabIndex: 1,
                title: "A", url: "https://example.org/active", isActive: true)
            registry.updateActiveTab(a)
            var selectionTargets: [Int] = []
            do {
                let metadata = try AppleEventsSafariBridge.decodeActiveTabMetadata(activeRaw)
                registry.updateActiveTab(metadata)
                selectionTargets.append(metadata.windowId)
                Issue.record("Unreadable current window must fail before selection or registry admission")
            } catch { #expect((error as? SafariContextError) == .pageTransition) }
            #expect(registry.activeTab?.windowId == 202 && selectionTargets.isEmpty)
            let workspaceRaw = try #require(context.evaluateScript("fetchWorkspace('{}')")?.toString())
            let workspaceObj = try #require(try JSONSerialization.jsonObject(with: Data(workspaceRaw.utf8)) as? [String: Any])
            #expect(workspaceObj["error"] as? String == "no_tab")
            #expect((workspaceObj["windows"] as? [[String: Any]])?.isEmpty == true)
            do {
                _ = try AppleEventsSafariBridge.decodeWorkspaceMetadata(workspaceRaw)
                Issue.record("Unreadable current window must not become a successful empty inventory")
            } catch { #expect((error as? SafariContextError) == .pageTransition) }
            context.evaluateScript("win2.\(field) = savedCurrentMethod;")
        }

        context.evaluateScript("var savedAuthID = win2.id; win2.id = () => { throw { errorNumber: -1743 }; };")
        context.evaluateScript("fetchActiveTab('{}')")
        #expect(context.exception?.toString()?.contains("-1743") == true)
        context.exception = nil
        context.evaluateScript("win2.id = savedAuthID;")

        // Workspace snapshot puts preferred/frontmost visible window first.
        let workspaceRaw = try #require(context.evaluateScript(#"fetchWorkspace('{"preferredWindowID":202}')"#)?.toString())
        let snapshot = try SafariSnapshotParser.parseJSON(Data(workspaceRaw.utf8))
        #expect(snapshot.windows.first?.id == 202)
        #expect(snapshot.frontActiveTab?.url == "https://example.org/active")

        // openWebURL with newWindow:false opens inside win2 without creating a new Safari window.
        let openedRaw = try #require(context.evaluateScript(#"openWebURL('{"url":"https://example.org/child","windowID":202,"newWindow":false}')"#)?.toString())
        let opened = try #require(try JSONSerialization.jsonObject(with: Data(openedRaw.utf8)) as? [String: Any])
        #expect(opened["windowId"] as? Int == 202)
        #expect(context.objectForKeyedSubscript("createdDocs")?.toInt32() == 0)
        #expect(context.objectForKeyedSubscript("pushedTabs")?.toInt32() == 1)

        // Verify macOS OSAKit JavaScript compiler accepts the exact production bridge module.
        let lang = try #require(OSALanguage(forName: "JavaScript"))
        let osaScript = OSAScript(source: AppleEventsSafariBridge.bridgeModuleSource, language: lang)
        var err: NSDictionary?
        #expect(osaScript.compileAndReturnError(&err) && err == nil)
    }
}
