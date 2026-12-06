import Foundation
import Testing
@testable import SafariPiCore

struct A2UISurfaceTests {
    @Test func standardV10LifecycleAppliesAndDeletesSurfacesAcrossBatches() throws {
        var store = A2UISurfaceStore()

        let createBatch: [String: Any] = [
            "messages": [
                [
                    "createSurface": [
                        "surfaceId": "draft_confirm",
                        "title": "确认表单草稿",
                        "subtitle": "提交前核对以下内容",
                        "root": "root"
                    ]
                ],
                [
                    "updateComponents": [
                        "surfaceId": "draft_confirm",
                        "components": [
                            ["id": "root", "component": "Column", "children": ["email_input", "agree_box", "actions"]],
                            ["id": "email_input", "component": "TextField", "label": "Work Email", "value": ["path": "/form/email"]],
                            ["id": "agree_box", "component": "CheckBox", "label": "Confirm draft", "value": ["path": "/form/confirmed"]],
                            ["id": "actions", "component": "Row", "children": ["apply_btn"]],
                            ["id": "apply_btn", "component": "Button", "label": "写入草稿", "style": "primary", "action": ["name": "apply_draft", "context": ["email": ["path": "/form/email"]]]]
                        ]
                    ]
                ],
                [
                    "updateDataModel": [
                        "surfaceId": "draft_confirm",
                        "path": "/form",
                        "value": ["email": "alice@example.com", "confirmed": true]
                    ]
                ]
            ]
        ]

        let summary = try store.apply(rawPayload: createBatch, scope: "scope-a")
        #expect(summary.appliedMessages == 3)
        #expect(summary.touchedSurfaceIDs == ["draft_confirm"])
        #expect(summary.deletedSurfaceIDs.isEmpty)
        #expect(summary.activeSurfaceCount == 1)

        let surfacesA = store.surfaces(forScope: "scope-a")
        #expect(surfacesA.count == 1)
        let surface = try #require(surfacesA.first)
        #expect(surface.title == "确认表单草稿")
        #expect(surface.components.count == 5)
        #expect(surface.components["email_input"]?.bindPath == "/form/email")
        #expect(surface.components["agree_box"]?.bindPath == "/form/confirmed")
        #expect(A2UIJSONPointer.get("/form/email", in: surface.dataModel)?.stringValue == "alice@example.com")
        #expect(A2UIJSONPointer.get("/form/confirmed", in: surface.dataModel)?.boolValue == true)

        // Two-way user edit in SwiftUI updates the stored DataModel cleanly
        store.updateDataValue(scope: "scope-a", surfaceId: "draft_confirm", path: "/form/email", value: .string("bob@example.org"))
        let editedSurface = try #require(store.surfaces(forScope: "scope-a").first)
        let btnAction = try #require(editedSurface.components["apply_btn"]?.action)
        let dispatched = try #require(store.formatUserAction(
            scope: "scope-a",
            surfaceId: "draft_confirm",
            buttonLabel: "写入草稿",
            action: btnAction,
            language: .zh
        ))
        #expect(dispatched.displayText == "已触发「写入草稿」（确认表单草稿）")
        #expect(dispatched.agentPrompt.hasPrefix("[A2UI Action]\n"))
        #expect(dispatched.agentPrompt.contains("bob@example.org"))
        #expect(dispatched.agentPrompt.contains("\"apply_draft\""))

        // Delete surface cleanly
        let delSummary = try store.apply(rawPayload: ["deleteSurface": ["surfaceId": "draft_confirm"]], scope: "scope-a")
        #expect(delSummary.deletedSurfaceIDs == ["draft_confirm"])
        #expect(store.surfaces(forScope: "scope-a").isEmpty)
    }

    @Test func supportsV08WrappedFormatShorthandRenderAndScopeIsolation() throws {
        var store = A2UISurfaceStore()

        let jsonStr = """
        {
          "action": "render",
          "surfaceId": "quiz",
          "title": "概念测验",
          "root": "root",
          "components": [
            { "id": "root", "component": "Column", "children": ["prompt_txt", "picker", "depth_slider"] },
            { "id": "prompt_txt", "component": { "Text": { "text": { "path": "@/quiz/question" }, "usageHint": "h3" } } },
            { "id": "picker", "component": "ChoicePicker", "label": "选择正确解释", "multiSelect": true, "value": { "path": "/quiz/selected" }, "options": [
              { "value": "opt_a", "label": "仅注意力权重" },
              { "value": "opt_b", "label": "多头自注意力" }
            ] },
            { "id": "depth_slider", "component": "Slider", "label": "置信度", "minValue": 0, "maxValue": 100, "step": 10, "value": { "path": "/quiz/confidence" } }
          ],
          "dataModel": {
            "quiz": {
              "question": "Transformer 的核心机制是什么？",
              "selected": ["opt_b"],
              "confidence": 80,
              "flag": true,
              "count": 1
            }
          }
        }
        """
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(jsonStr.utf8)) as? [String: Any])
        let summary = try store.apply(rawPayload: raw, scope: "tab-1")
        #expect(summary.activeSurfaceCount == 1)

        // Strictly isolated per scope
        #expect(store.surfaces(forScope: "tab-1").count == 1)
        #expect(store.surfaces(forScope: "tab-2").isEmpty)

        let quiz = try #require(store.surfaces(forScope: "tab-1").first)
        #expect(quiz.components["prompt_txt"]?.kind == .text)
        #expect(quiz.components["prompt_txt"]?.variant == "h3")
        #expect(quiz.components["prompt_txt"]?.text?.resolveString(in: quiz.dataModel) == "Transformer 的核心机制是什么？")
        #expect(quiz.components["picker"]?.multiSelect == true)
        #expect(A2UIJSONPointer.get("/quiz/flag", in: quiz.dataModel) == .bool(true))
        #expect(A2UIJSONPointer.get("/quiz/count", in: quiz.dataModel) == .number(1))

        // Clearing tab-2 leaves tab-1 untouched
        store.clear(scope: "tab-2")
        #expect(store.surfaces(forScope: "tab-1").count == 1)
        store.clear(scope: "tab-1")
        #expect(store.surfaces(forScope: "tab-1").isEmpty)
    }

    @Test func rejectsDisallowedComponentsCyclesDepthOverflowAndUnsafeURLsAtomically() throws {
        var store = A2UISurfaceStore()

        // Seed valid baseline surface to confirm atomic rollback on failed batches
        _ = try store.apply(rawPayload: [
            "action": "render",
            "surfaceId": "safe",
            "components": [["id": "root", "component": "Text", "text": "Safe"]]
        ], scope: "s1")

        // 1. Forbidden executable/HTML component types
        #expect(throws: A2UIError.unsupportedComponentType("WebView")) {
            _ = try store.apply(rawPayload: [
                "messages": [
                    ["createSurface": ["surfaceId": "bad"]],
                    ["updateComponents": ["surfaceId": "bad", "components": [
                        ["id": "root", "component": "WebView", "text": "<script>alert(1)</script>"]
                    ]]]
                ]
            ], scope: "s1")
        }
        // Baseline must remain untouched after failed batch
        #expect(store.surfaces(forScope: "s1").map(\.id) == ["safe"])

        // 2. Cycle detection
        #expect(throws: A2UIError.treeCycleDetected("a")) {
            _ = try store.apply(rawPayload: [
                "action": "render",
                "surfaceId": "cycle",
                "root": "a",
                "components": [
                    ["id": "a", "component": "Column", "children": ["b"]],
                    ["id": "b", "component": "Row", "children": ["a"]]
                ]
            ], scope: "s1")
        }

        // 3. Tree depth exceeded (> maxTreeDepth = 8)
        let deepNodes: [[String: Any]] = (0..<9).map { idx in
            if idx < 8 {
                return ["id": "n\(idx)", "component": "Column", "children": ["n\(idx + 1)"]]
            }
            return ["id": "n\(idx)", "component": "Text", "text": "Leaf"]
        }
        #expect(throws: A2UIError.treeDepthExceeded) {
            _ = try store.apply(rawPayload: [
                "action": "render",
                "surfaceId": "deep",
                "root": "n0",
                "components": deepNodes
            ], scope: "s1")
        }

        // 4. Component count limit (> 48)
        let tooMany = (0..<49).map { ["id": "t\($0)", "component": "Text", "text": "\($0)"] }
        #expect(throws: A2UIError.tooManyComponents) {
            _ = try store.apply(rawPayload: [
                "action": "render",
                "surfaceId": "huge",
                "root": "t0",
                "components": tooMany
            ], scope: "s1")
        }

        // 5. Non-public open_url actions rejected
        for badURL in ["javascript:alert(1)", "file:///etc/passwd", "http://localhost:8080"] {
            #expect(throws: A2UIError.unsafeActionURL(badURL)) {
                _ = try store.apply(rawPayload: [
                    "action": "render",
                    "surfaceId": "bad_link",
                    "components": [[
                        "id": "root",
                        "component": "Button",
                        "label": "Open",
                        "action": ["name": "open_url", "context": ["url": badURL]]
                    ]]
                ], scope: "s1")
            }
        }

        // Public https link succeeds
        _ = try store.apply(rawPayload: [
            "action": "render",
            "surfaceId": "good_link",
            "components": [[
                "id": "root",
                "component": "Button",
                "label": "Open Paper",
                "action": ["name": "open_url", "context": ["url": "https://arxiv.org/abs/1706.03762"]]
            ]]
        ], scope: "s1")
        let linkSurface = try #require(store.surfaces(forScope: "s1").last)
        let validated = try linkSurface.components["root"]?.action?.validatedPublicURL(in: linkSurface.dataModel)
        #expect(validated?.absoluteString == "https://arxiv.org/abs/1706.03762")

        // 6. Bounds maxSurfacesPerScope = 4 cleanly by evicting oldest
        for i in 1...5 {
            _ = try store.apply(rawPayload: [
                "action": "render",
                "surfaceId": "cap-\(i)",
                "components": [["id": "root", "component": "Text", "text": "Item \(i)"]]
            ], scope: "cap-scope")
        }
        #expect(store.surfaces(forScope: "cap-scope").map(\.id) == ["cap-2", "cap-3", "cap-4", "cap-5"])
    }
}
