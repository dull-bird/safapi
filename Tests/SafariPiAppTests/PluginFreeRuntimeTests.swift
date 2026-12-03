import Foundation
import Testing
import SafariPiCore
@testable import SafariPiApp

@MainActor
struct PluginFreeRuntimeTests {
    @Test func absentExtensionDoesNotResolveContainerConsumeOldFilesOrStartPolling() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-no-extension-" + UUID().uuidString)
        let old = root.appendingPathComponent("Library/Application Support/SafaPiExtension")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = [SafariExtensionConfig.stateFileName, SafariExtensionConfig.pendingQuoteFileName]
        for name in names { try Data("old-data-must-stay".utf8).write(to: old.appendingPathComponent(name)) }
        var resolutions = 0
        let bridge = SafariExtensionBridge(sharedContainerResolver: { resolutions += 1; return root })
        try #require(!bridge.isResearchExtensionBundled)
        var callbacks = 0
        bridge.onSnapshotChanged = { _ in callbacks += 1 }
        bridge.onQuoteReceipt = { _, _ in callbacks += 1 }
        bridge.start()
        #expect(!bridge.isRunning)
        #expect(!bridge.isExtensionConnected)
        #expect(bridge.sharedDirectory(create: true) == nil)
        #expect(bridge.reloadState() == nil)
        bridge.claimPendingQuote()
        bridge.refreshEnablementState()
        bridge.openSafariExtensionPreferences()
        #expect(bridge.isExtensionEnabledInSafari == nil)
        #expect(await bridge.sendCommand(SafariExtensionCommand(action: .syncNow)) == nil)
        #expect(bridge.matchActiveTab(tabIndex: 1, url: "https://example.org") == nil)
        #expect(bridge.livePhysicalTabs() == nil)
        #expect(await bridge.openOwnedTempTab(url: "https://example.org", scopeID: "scope") == nil)
        let close = await bridge.closeOwnedTempTabs(scopeID: "scope")
        #expect(close["ok"] as? Bool == false)
        #expect(close["closedCount"] as? Int == 0)
        #expect(resolutions == 0)
        #expect(callbacks == 0)
        #expect(bridge.statusSummary.contains("无需 Safari 扩展"))
        for name in names { #expect(try Data(contentsOf: old.appendingPathComponent(name)) == Data("old-data-must-stay".utf8)) }
        #expect(!FileManager.default.fileExists(atPath: old.appendingPathComponent(SafariExtensionConfig.pendingCommandFileName).path))
        bridge.stop()
    }
}
