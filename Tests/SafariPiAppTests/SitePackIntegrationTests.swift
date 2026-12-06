import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor private final class SitePackBridgeStub: ReadingObservationBridge {
    var capturedSiteExtract: [String: Any]?
    var returnedFields: [String: String] = ["difficulty": "Medium", "topics": "Hash Table"]

    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        let op = request["operation"] as? String ?? ""
        if op == "prepare_reading" {
            capturedSiteExtract = request["siteExtract"] as? [String: Any]
            return [
                "url": tab.url,
                "documentId": "doc-lc",
                "preparationId": "prep-lc",
                "revision": 0,
                "quietMs": 2000.0,
                "blocks": [["elementId": "e1", "text": "Given an array of integers nums and an integer target, return indices."]],
                "outline": ["1. Two Sum"],
                "siteFields": returnedFields
            ]
        }
        return ["url": tab.url, "documentId": "doc-lc", "preparationId": "prep-lc", "revision": 0, "quietMs": 2000.0]
    }
}

@MainActor struct SitePackIntegrationTests {
    private func builtInSitePacksURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/SitePacks", isDirectory: true)
    }

    @Test func managerHotReloadsCustomPackAndPersistsEnableToggle() throws {
        let suite = "SafaPiSitePacks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let fm = FileManager.default
        let userDir = fm.temporaryDirectory.appendingPathComponent("safapi-user-packs-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: userDir) }

        let manager = SitePackManager(defaults: defaults, builtInDirectoryURL: builtInSitePacksURL(), userDirectoryURL: userDir)
        #expect(manager.matchedPack(for: "https://store.example.com/product/42") == nil)

        manager.setEnabled(false, for: "leetcode")
        #expect(manager.matchedPack(for: "https://leetcode.com/problems/two-sum") == nil)

        let customPack = """
        {
          "schemaVersion": 1,
          "id": "shop-helper",
          "name": { "zh": "商品参数提取", "en": "Shop Helper" },
          "priority": 70,
          "match": { "hosts": ["store.example.com"] },
          "extract": { "fields": { "price": ".product-price" } },
          "quickActions": [
            { "id": "compare", "label": "对比规格", "icon": "scale.3d", "prompt": "列出核心参数与短板。" }
          ]
        }
        """
        try Data(customPack.utf8).write(to: userDir.appendingPathComponent("shop-helper.json"))
        manager.reload()

        let matched = try #require(manager.matchedPack(for: "https://store.example.com/product/42"))
        #expect(matched.id == "shop-helper")
        #expect(matched.source == .user)

        let restored = SitePackManager(defaults: defaults, builtInDirectoryURL: builtInSitePacksURL(), userDirectoryURL: userDir)
        #expect(!restored.isEnabled("leetcode"))
        #expect(restored.matchedPack(for: "https://store.example.com/product/42")?.id == "shop-helper")
    }

    @Test func readingCompanionForwardsSiteExtractIncludesPackMetadataAndRespectsProactiveOptOut() async throws {
        let suite = "SafaPiSiteExtract." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-companion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let manager = SitePackManager(
            defaults: defaults,
            builtInDirectoryURL: builtInSitePacksURL(),
            userDirectoryURL: root.appendingPathComponent("empty-user-packs", isDirectory: true)
        )
        let bridge = SitePackBridgeStub()
        let companion = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )
        companion.sitePacks = manager
        companion.globalObservation = true
        companion.proactiveEnabled = true

        let lcTab = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Two Sum - LeetCode",
            url: "https://leetcode.cn/problems/two-sum/",
            host: "leetcode.cn",
            isActive: true
        )
        await companion.prepare(lcTab)

        let forwardedFields = try #require(bridge.capturedSiteExtract?["fields"] as? [String: String])
        #expect(forwardedFields.keys.contains("difficulty"))

        let context = try #require(companion.proactiveContext())
        let fields = try #require(context["siteFields"] as? [String: String])
        #expect(fields["difficulty"] == "Medium")
        let packDict = try #require(context["sitePack"] as? [String: Any])
        #expect(packDict["id"] as? String == "leetcode")
        #expect((packDict["introGuidance"] as? String)?.isEmpty == false)

        // Built-in mail-draft pack opts out of proactive overview even when proactiveEnabled = true
        companion.reset()
        let mailTab = TrackedTabInfo(
            id: "1:2",
            windowId: 1,
            tabIndex: 2,
            title: "Inbox",
            url: "https://mail.example.com/thread/1",
            host: "mail.example.com",
            isActive: true
        )
        await companion.prepare(mailTab)
        #expect(companion.proactiveContext() == nil)
    }

    @Test func sitePackA2UIStarterCardRendersIntoPiRpcClient() throws {
        let suite = "SafaPiPackA2UI." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-rpc-\(UUID().uuidString)", isDirectory: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }

        let manager = SitePackManager(
            defaults: defaults,
            builtInDirectoryURL: builtInSitePacksURL(),
            userDirectoryURL: folder.appendingPathComponent("user-packs", isDirectory: true)
        )
        let arxivPack = try #require(manager.matchedPack(for: "https://arxiv.org/abs/1706.03762"))
        let starterAction = try #require(arxivPack.quickActions.first { $0.a2uiSurfaceJSON != nil }?.toChatQuickAction(packID: arxivPack.id, language: .zh))
        let rawJSON = try #require(starterAction.a2uiSurfaceJSON)
        let payload = try #require(JSONSerialization.jsonObject(with: Data(rawJSON.utf8)) as? [String: Any])

        let backend = PiRpcClient(preferences: CompanionPreferences(defaults: defaults), conversations: ConversationArchive(root: folder))
        backend.disableChildLaunch = true
        defer { backend.stop() }

        let result = backend.applyA2UIBridgeOperation(payload, scope: backend.displayedConversationScope)
        #expect(result["ok"] as? Bool == true)
        #expect(backend.displayedA2UISurfaces.count == 1)
        #expect(backend.displayedA2UISurfaces.first?.id == "paper_study_card")
    }
}
