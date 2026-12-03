import Foundation
import Testing
@testable import SafariPiCore

struct SafariTabRegistryTests {
    @Test func tracksActiveSwitchesAndCrossTabArxivAndGithubRelationships() {
        var registry = SafariTabRegistry()

        let snap1 = SafariWorkspaceSnapshot(
            source: .appleEventsMetadataOnly,
            windows: [
                SafariWindowMetadata(
                    id: 1,
                    name: "Research",
                    tabs: [
                        SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Attention Is All You Need (1706.03762)", url: "https://arxiv.org/abs/1706.03762", isActive: true),
                        SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "AlphaXiv Discussion 1706.03762", url: "https://alphaxiv.org/abs/1706.03762", isActive: false),
                        SafariTabMetadata(id: "1:3", windowId: 1, tabIndex: 3, title: "Transformer Repo", url: "https://github.com/example/transformer/issues", isActive: false),
                        SafariTabMetadata(id: "1:4", windowId: 1, tabIndex: 4, title: "Transformer PRs", url: "https://github.com/example/transformer/pulls", isActive: false)
                    ]
                )
            ]
        )

        #expect(registry.update(from: snap1) == true)
        #expect(registry.activeTab?.id == "1:1")
        #expect(registry.previousTab == nil)

        let relatedToArxiv = registry.relatedTabs(for: "1:1")
        #expect(relatedToArxiv.count == 1)
        #expect(relatedToArxiv[0].tab.id == "1:2")
        #expect(relatedToArxiv[0].reason == "1706.03762")

        let relatedToGithub = registry.relatedTabs(for: "1:3")
        #expect(relatedToGithub.count == 1)
        #expect(relatedToGithub[0].tab.id == "1:4")
        #expect(relatedToGithub[0].reason == "example/transformer")

        // Switch active tab to 1:3 -> 1:1 becomes previousTab
        let snap2 = SafariWorkspaceSnapshot(
            source: .appleEventsMetadataOnly,
            windows: [
                SafariWindowMetadata(
                    id: 1,
                    name: "Research",
                    tabs: [
                        SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "Attention Is All You Need (1706.03762)", url: "https://arxiv.org/abs/1706.03762", isActive: false),
                        SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "AlphaXiv Discussion 1706.03762", url: "https://alphaxiv.org/abs/1706.03762", isActive: false),
                        SafariTabMetadata(id: "1:3", windowId: 1, tabIndex: 3, title: "Transformer Repo", url: "https://github.com/example/transformer/issues", isActive: true),
                        SafariTabMetadata(id: "1:4", windowId: 1, tabIndex: 4, title: "Transformer PRs", url: "https://github.com/example/transformer/pulls", isActive: false)
                    ]
                )
            ]
        )
        #expect(registry.update(from: snap2) == true)
        #expect(registry.activeTab?.id == "1:3")
        #expect(registry.previousTab?.id == "1:1")
        #expect(registry.update(from: snap2) == false)

        // Find tabs by query across title/url/shared keys
        let found = registry.findTabs(query: "1706.03762")
        #expect(found.count == 2)
    }

    @Test func compactAwarenessHeaderStaysBoundedWithManyTabs() {
        var registry = SafariTabRegistry()
        let tabs = (1...30).map { idx in
            SafariTabMetadata(
                id: "1:\(idx)",
                windowId: 1,
                tabIndex: idx,
                title: "Very Long Paper Title Number \(idx) About Multimodal Reasoning And Geometry",
                url: "https://example.org/docs/\(idx)",
                isActive: idx == 1
            )
        }
        _ = registry.update(from: SafariWorkspaceSnapshot(
            source: .appleEventsMetadataOnly,
            windows: [SafariWindowMetadata(id: 1, name: "Main", tabs: tabs)]
        ))

        let header = registry.buildCompactAwarenessHeader(maxTabs: 10, maxTitleChars: 40)
        #expect(header != nil)
        #expect(header!.contains("<safari_awareness>"))
        #expect(header!.contains("<open_tabs count=\"30\">"))
        #expect(header!.contains("+20 more tabs"))
        #expect(header!.count < 1600)
    }
}
