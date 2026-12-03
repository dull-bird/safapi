import Foundation
import Testing
@testable import SafariPiCore

struct ObservationCadenceTests {
    @Test func globalScopeIsExplicitAndCannotOverrideExclusionsOrSensitivePages() {
        #expect(!CompanionPrivacy.allows("https://example.com/", hosts: []))
        #expect(CompanionPrivacy.allows("https://example.com/", hosts: [], global: true))
        #expect(!CompanionPrivacy.allows("https://sub.example.com/", hosts: ["sub.example.com"], global: true, excludedHosts: ["example.com"]))
        #expect(!CompanionPrivacy.allows("https://example.com/", hosts: [], global: true, paused: true))
        for raw in ["https://mail.google.com/mail", "http://localhost/", "https://example.com/login", "https://example.com/a?token=x", "file:///x"] {
            #expect(!CompanionPrivacy.allows(raw, hosts: [], global: true))
        }
    }
    @Test func budgetsAndBackgroundGateAreBounded() {
        #expect(ObservationCadence.activeInterval(idle: false, lowPower: false) == 5)
        #expect(ObservationCadence.workspaceInterval(idle: false, lowPower: false) == 60)
        for lowPower in [true, false] {
            #expect(ObservationCadence.activeInterval(idle: true, lowPower: lowPower) == 30)
            #expect(ObservationCadence.workspaceInterval(idle: true, lowPower: lowPower) == 120)
        }
        #expect(!ObservationCadence.mayRead(running: true, hidden: false, minimized: false, foreground: false, enabled: true, blocked: false))
        #expect(!ObservationCadence.mayRead(running: true, hidden: true, minimized: false, foreground: true, enabled: true, blocked: false))
        #expect(!ObservationCadence.mayRead(running: true, hidden: false, minimized: true, foreground: true, enabled: true, blocked: false))
        #expect(!ObservationCadence.mayRead(running: true, hidden: false, minimized: false, foreground: true, enabled: false, blocked: false))
        #expect(!ObservationCadence.mayRead(running: true, hidden: false, minimized: false, foreground: true, enabled: true, blocked: true))
    }
    @Test func lightweightPatchPreservesOtherTabsAndWorkspaceTimestamp() {
        var registry = SafariTabRegistry()
        let date = Date()
        let a = SafariTabMetadata(id: "1:1", windowId: 1, tabIndex: 1, title: "A", url: "https://a.example/", isActive: true)
        let b = SafariTabMetadata(id: "1:2", windowId: 1, tabIndex: 2, title: "B", url: "https://b.example/", isActive: false)
        registry.update(from: SafariWorkspaceSnapshot(source: .appleEventsMetadataOnly, windows: [.init(id: 1, name: "", tabs: [a,b])]), now: date)
        let switched = SafariTabMetadata(id: b.id, windowId: 1, tabIndex: 2, title: "B new", url: b.url, isActive: true)
        registry.updateActiveTab(switched)
        #expect(registry.activeTab?.title == "B new")
        #expect(registry.previousTab?.id == a.id && registry.tabs.count == 2)
        #expect(registry.lastUpdatedAt == date)
    }
}
