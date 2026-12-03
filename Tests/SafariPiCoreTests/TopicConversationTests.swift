import Foundation
import Testing
@testable import SafariPiCore

struct TopicConversationTests {
    private func tab(_ index: Int, url: String, window: Int = 1) -> TrackedTabInfo {
        .init(id: "\(window):\(index)", windowId: window, tabIndex: index, title: "Synthetic", url: url, host: "example.org", isActive: true)
    }
    @Test func separatePagesAndSharedResearchWindow() {
        var registry = TopicConversations()
        let a = tab(1, url: "https://example.org/a"), b = tab(2, url: "https://example.org/b")
        let aScope = registry.scope(for: a, allTabs: [a,b])
        let bScope = registry.scope(for: b, allTabs: [a,b])
        #expect(aScope != bScope)
        #expect(registry.scope(for: a, allTabs: [a,b]) == aScope)
        let child = tab(1, url: "https://example.org/child", window: 2)
        let topic = registry.create(id: aScope, name: "Mechanics", windowID: 2)
        #expect(registry.scope(for: child, allTabs: [a,b,child]) == aScope)
        #expect(registry.topic(for: a)?.id == topic.id)
        #expect(Set(registry.members(of: topic.id, in: [a,b,child]).map(\.id)) == [a.id, child.id])
        #expect(registry.scope(for: b, allTabs: [a,b,child]) == bScope)
    }
    @Test func duplicatePagesStartFreshAndDoNotInheritTheClosedOriginal() {
        var registry = TopicConversations()
        let a = tab(1, url: "https://example.org/same"), b = tab(2, url: "https://example.org/same")
        let original = registry.scope(for: a, allTabs: [a])
        let firstDuplicate = registry.scope(for: a, allTabs: [a,b])
        let otherDuplicate = registry.scope(for: b, allTabs: [a,b])
        #expect(firstDuplicate != original && firstDuplicate != otherDuplicate)
        #expect(registry.scope(for: b, allTabs: [b]) != original)
    }
    @Test func reorderingDistinctURLsDoesNotSwapTheirContexts() {
        var registry = TopicConversations()
        let a = tab(1, url: "https://example.org/a"), b = tab(2, url: "https://example.org/b")
        let scope = registry.scope(for: a, allTabs: [a,b])
        let moved = tab(2, url: a.url)
        #expect(registry.scope(for: moved, allTabs: [tab(1,url:b.url), moved]) == scope)
    }

    @Test func safariNativeTabGroupPickerParsesLocalizedLabelsAndProducesStableUUIDs() {
        #expect(SafariTabGroupParser.parsePickerDescription("标签页组选择器") == nil)
        #expect(SafariTabGroupParser.parsePickerDescription("Tab Group picker") == nil)
        #expect(SafariTabGroupParser.parsePickerDescription("標籤頁群組選擇器") == nil)
        #expect(SafariTabGroupParser.parsePickerDescription("分頁群組選擇器") == nil)
        #expect(SafariTabGroupParser.parsePickerDescription("无关按钮") == nil)

        #expect(SafariTabGroupParser.parsePickerDescription("标签页组选择器，目前已选择物理研究标签页组") == "物理研究")
        #expect(SafariTabGroupParser.parsePickerDescription("Tab Group picker, Paper Reading Tab Group is currently selected") == "Paper Reading")
        #expect(SafariTabGroupParser.parsePickerDescription("標籤頁群組選擇器，目前已選取「AI 論文」標籤頁群組") == "AI 論文")
        #expect(SafariTabGroupParser.parsePickerDescription("分頁群組選擇器，現已選擇科研分頁群組") == "科研")

        let id1 = SafariTabGroupParser.deterministicScopeID(forGroupName: "物理研究")
        let id2 = SafariTabGroupParser.deterministicScopeID(forGroupName: "物理研究")
        let other = SafariTabGroupParser.deterministicScopeID(forGroupName: "Swift开发")
        #expect(id1 == id2 && id1 != other)
        #expect(UUID(uuidString: id1) != nil && UUID(uuidString: other) != nil)
    }

    @Test func singleWindowNativeTabGroupsShareWithinGroupAndIsolateAcrossGroups() {
        var registry = TopicConversations()
        let a = tab(1, url: "https://example.org/paper-1", window: 1)
        let b = tab(2, url: "https://example.org/paper-2", window: 1)
        let c = tab(1, url: "https://example.org/news", window: 1)

        let group1A = registry.scope(for: a, allTabs: [a, b], nativeTabGroup: "论文阅读")
        let group1B = registry.scope(for: b, allTabs: [a, b], nativeTabGroup: "论文阅读")
        let group2C = registry.scope(for: c, allTabs: [c], nativeTabGroup: "日常资讯")
        let backToGroup1 = registry.scope(for: a, allTabs: [a, b], nativeTabGroup: "论文阅读")

        #expect(group1A == group1B)
        #expect(group1A != group2C)
        #expect(backToGroup1 == group1A)
        #expect(UUID(uuidString: group1A) != nil)
    }

    @Test func sameWindowAutoLinkSharesConversationWithoutHijackingUnrelatedTabsAndSurvivesRedirect() {
        var registry = TopicConversations()
        let now = Date()
        let source = tab(1, url: "https://example.org/article", window: 1)
        let unrelated = tab(2, url: "https://mail.example.org/inbox", window: 1)
        let sourceScope = registry.scope(for: source, allTabs: [source, unrelated], now: now)
        let unrelatedScope = registry.scope(for: unrelated, allTabs: [source, unrelated], now: now)

        registry.linkOpenedTab(
            sourceTab: source,
            sourceScope: sourceScope,
            openedWindowID: 1,
            openedTabIndex: 3,
            openedURL: "https://example.org/short-link",
            now: now
        )
        let initialOpened = tab(3, url: "https://example.org/short-link", window: 1)
        #expect(registry.scope(for: initialOpened, allTabs: [source, unrelated, initialOpened], now: now.addingTimeInterval(0.5)) == sourceScope)

        let redirected = tab(3, url: "https://example.org/final-destination", window: 1)
        #expect(registry.scope(for: redirected, allTabs: [source, unrelated, redirected], now: now.addingTimeInterval(1.5)) == sourceScope)
        // Unrelated tab in the same window remains isolated!
        #expect(registry.scope(for: unrelated, allTabs: [source, unrelated, redirected], now: now.addingTimeInterval(2.0)) == unrelatedScope)
        #expect(unrelatedScope != sourceScope)

        let members = Set(registry.members(of: sourceScope, in: [source, unrelated, redirected]).map(\.id))
        #expect(members == [source.id, redirected.id])
    }
}
