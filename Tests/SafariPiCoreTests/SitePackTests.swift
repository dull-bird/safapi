import Foundation
import Testing
@testable import SafariPiCore

struct SitePackTests {
    private func builtInSitePacksURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/SitePacks", isDirectory: true)
    }

    @Test func loadsAllBuiltInPacksCleanlyWithValidRegexesAndEmbeddedA2UI() throws {
        let registry = SitePackRegistry.load(
            builtInDirectory: builtInSitePacksURL(),
            userDirectory: nil
        )
        #expect(registry.loadErrors.isEmpty)
        let ids = Set(registry.packs.map(\.id))
        #expect(ids == ["bilibili", "youtube", "arxiv-paper", "github", "leetcode", "tech-docs", "discussion", "mail-draft"])

        for pack in registry.packs {
            #expect(pack.source == .builtIn)
            #expect(!pack.name.text(for: .zh).isEmpty)
            #expect(!pack.name.text(for: .en).isEmpty)
            let a2uiZh = pack.proactive?.a2uiGuidance?.text(for: .zh).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let a2uiEn = pack.proactive?.a2uiGuidance?.text(for: .en).trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            #expect(!a2uiZh.isEmpty, "Missing zh proactive.a2uiGuidance in \(pack.id)")
            #expect(!a2uiEn.isEmpty, "Missing en proactive.a2uiGuidance in \(pack.id)")
            for action in pack.quickActions {
                #expect(PageIntentSuggestions.allowedIcons.contains(action.icon))
                if let a2uiJSON = action.a2uiSurfaceJSON {
                    let obj = try #require(JSONSerialization.jsonObject(with: Data(a2uiJSON.utf8)) as? [String: Any])
                    var store = A2UISurfaceStore()
                    let summary = try store.apply(rawPayload: obj, scope: "test")
                    #expect(summary.activeSurfaceCount == 1)
                }
            }
        }
    }

    @Test func matchesSpecificityExclusionsAndRejectsUnsafeOrigins() {
        let registry = SitePackRegistry.load(builtInDirectory: builtInSitePacksURL(), userDirectory: nil)

        #expect(registry.match(url: "https://leetcode.cn/problems/two-sum")?.id == "leetcode")
        #expect(registry.match(url: "https://www.bilibili.com/video/BV1xx411c7mD")?.id == "bilibili")
        #expect(registry.match(url: "https://www.youtube.com/watch?v=abcdefghijk")?.id == "youtube")
        #expect(registry.match(url: "https://github.com/apple/swift")?.id == "github")
        #expect(registry.match(url: "https://github.com/search?q=swift") == nil)
        #expect(registry.match(url: "https://arxiv.org/abs/1706.03762")?.id == "arxiv-paper")
        #expect(registry.match(url: "https://arxiv.org/search/?query=transformer") == nil)
        #expect(registry.match(url: "https://example.org/paper", pageKind: "pdf")?.id == "arxiv-paper")
        #expect(registry.match(url: "https://docs.python.org/3/library/asyncio.html")?.id == "tech-docs")
        #expect(registry.match(url: "https://www.zhihu.com/question/12345")?.id == "discussion")
        #expect(registry.match(url: "https://mail.google.com/mail/u/0/")?.id == "mail-draft")
        #expect(registry.match(url: "https://mail.google.com/mail/u/0/")?.proactive?.enabled == false)

        // Built-in packs leave arbitrary neutral sites unmatched
        #expect(registry.match(url: "https://example.org/about") == nil)

        // Private / non-http origins never match
        #expect(registry.match(url: "http://localhost:8000/video/BV1xx411c7mD") == nil)
        #expect(registry.match(url: "javascript:alert(1)") == nil)
        #expect(registry.match(url: "file:///Users/test/doc.pdf", pageKind: "pdf") == nil)
    }

    @Test func userPackOverridesBuiltInAndSecurityValidationRejectsUnsafeManifests() throws {
        let fm = FileManager.default
        let tempUser = fm.temporaryDirectory.appendingPathComponent("safapi-packs-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempUser, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempUser) }

        // Valid custom pack overriding github
        let overrideJSON = """
        {
          "schemaVersion": 1,
          "id": "github",
          "version": "2.0.0",
          "name": { "zh": "我的 GitHub 定制包", "en": "Custom GitHub Pack" },
          "priority": 90,
          "match": { "hosts": ["github.com"] },
          "quickActions": [
            { "id": "custom", "label": "Custom PR", "icon": "sparkles", "prompt": "Review PR diff carefully." }
          ]
        }
        """
        try Data(overrideJSON.utf8).write(to: tempUser.appendingPathComponent("github.json"))

        // Invalid 1: wildcard host
        let badWildcard = """
        { "schemaVersion": 1, "id": "bad-host", "name": "Bad", "match": { "hosts": ["*.example.com"] }, "quickActions": [{ "id": "a", "label": "A", "prompt": "Ask" }] }
        """
        try Data(badWildcard.utf8).write(to: tempUser.appendingPathComponent("bad-host.json"))

        // Invalid 2: disallowed A2UI WebView component
        let badA2UI = """
        {
          "schemaVersion": 1,
          "id": "bad-a2ui",
          "name": "Bad A2UI",
          "match": { "hosts": ["example.com"] },
          "quickActions": [{
            "id": "evil",
            "label": "Open",
            "a2uiSurface": {
              "action": "render",
              "surfaceId": "s1",
              "components": [{ "id": "root", "component": "WebView", "text": "<script>alert(1)</script>" }]
            }
          }]
        }
        """
        try Data(badA2UI.utf8).write(to: tempUser.appendingPathComponent("bad-a2ui.json"))

        // Invalid 3: malformed regex
        let badRegex = """
        {
          "schemaVersion": 1,
          "id": "bad-regex",
          "name": "Bad Regex",
          "match": { "hosts": ["example.com"], "pathPatterns": ["[unclosed"] },
          "quickActions": [{ "id": "a", "label": "A", "prompt": "Ask" }]
        }
        """
        try Data(badRegex.utf8).write(to: tempUser.appendingPathComponent("bad-regex.json"))

        let registry = SitePackRegistry.load(
            builtInDirectory: builtInSitePacksURL(),
            userDirectory: tempUser,
            disabledPackIDs: ["leetcode"]
        )

        // Built-in github superseded by user github
        let matchedGithub = try #require(registry.match(url: "https://github.com/apple/swift"))
        #expect(matchedGithub.source == .user)
        #expect(matchedGithub.version == "2.0.0")
        #expect(registry.packs.filter { $0.id == "github" }.count == 1)

        // Disabled leetcode no longer matches
        #expect(registry.match(url: "https://leetcode.cn/problems/two-sum") == nil)

        // All 3 invalid user packs reported cleanly and never loaded
        #expect(registry.loadErrors.count == 3)
        #expect(!registry.packs.contains { ["bad-host", "bad-a2ui", "bad-regex"].contains($0.id) })
    }
}
