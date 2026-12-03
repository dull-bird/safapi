import AppKit
import Foundation
import ImageIO
import Testing
import SwiftUI
@testable import SafariPiApp
import SafariPiCore

@MainActor private final class IconBridgeFixture: ReadingObservationBridge {
    var requests: [String] = []
    var responseURL: String?
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        requests.append(request["operation"] as? String ?? "")
        return ["url": responseURL ?? tab.url, "icons": ["https://example.com/site.png", "https://example.com/alternate.ico"]]
    }
}
private actor IconFetchFixture {
    var urls: [URL] = []
    let data: Data
    let fails: Bool
    var held: CheckedContinuation<Data, Never>?
    var waiter: CheckedContinuation<Void, Never>?
    let pauses: Bool
    init(data: Data, fails: Bool = false, pauses: Bool = false) { self.data = data; self.fails = fails; self.pauses = pauses }
    func fetch(_ url: URL) async throws -> Data {
        urls.append(url); waiter?.resume(); waiter = nil
        if fails { throw URLError(.networkConnectionLost) }
        if pauses { return await withCheckedContinuation { held = $0 } }
        return data
    }
    func waitForCall() async { if urls.isEmpty { await withCheckedContinuation { waiter = $0 } } }
    func release() { held?.resume(returning: data); held = nil }
}
@MainActor struct WebsiteIconLoaderTests {
    private var tab: TrackedTabInfo { .init(id: "icon-fixture", windowId: 1, tabIndex: 1, title: "Icon fixture", url: "https://example.com/read", host: "example.com", isActive: true) }
    private func png(width: Int = 2) -> Data {
        let context = CGContext(data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: 2))
        let data = NSMutableData(); let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil); CGImageDestinationFinalize(destination)
        return data as Data
    }
    @Test func headOnlyAndMemoryCacheWithRevocation() async {
        let bridge = IconBridgeFixture(), fetcher = IconFetchFixture(data: png())
        let loader = WebsiteIconLoader(bridge: bridge, fetch: fetcher.fetch)
        await loader.load(tab, allowed: false)
        #expect(bridge.requests.isEmpty)
        #expect((await fetcher.urls).isEmpty)
        await loader.load(tab, allowed: true)
        #expect(loader.image != nil && loader.status == .ready && loader.pageURL == tab.url)
        await loader.load(tab, allowed: true)
        #expect((await fetcher.urls).count == 1 && bridge.requests == ["favicon_metadata", "favicon_metadata"])
        await loader.load(tab, allowed: false)
        #expect(loader.image == nil && loader.pageURL == nil)
        await loader.load(tab, allowed: true)
        #expect((await fetcher.urls).count == 2)
    }
    @Test func errorsAreNegativelyCachedWithoutAlternateRequest() async {
        let bridge = IconBridgeFixture(), fetcher = IconFetchFixture(data: png(), fails: true)
        let loader = WebsiteIconLoader(bridge: bridge, fetch: fetcher.fetch)
        await loader.load(tab, allowed: true); await loader.load(tab, allowed: true)
        #expect(loader.status == .unavailable && loader.image == nil && loader.failure == "network_-1005")
        #expect((await fetcher.urls).map(\.absoluteString) == ["https://example.com/site.png"])
    }
    @Test func staleMetadataAndLateImageCannotReplaceCurrentPage() async {
        let bridge = IconBridgeFixture(), fetcher = IconFetchFixture(data: png(), pauses: true)
        let loader = WebsiteIconLoader(bridge: bridge, fetch: fetcher.fetch)
        bridge.responseURL = "https://example.com/another-page"
        await loader.load(tab, allowed: true)
        #expect((await fetcher.urls).isEmpty && loader.image == nil)
        bridge.responseURL = nil
        let task = Task { await loader.load(tab, allowed: true) }
        await fetcher.waitForCall(); loader.reset(); await fetcher.release(); await task.value
        #expect(loader.image == nil && loader.pageURL == nil && loader.status == .idle)
    }
    @Test func compactCurrentPageCardRendersWithIconAndTitle() async throws {
        let name = "SafaPiTests.icon." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let bridge = IconBridgeFixture(), fetcher = IconFetchFixture(data: png())
        let loader = WebsiteIconLoader(bridge: bridge, fetch: fetcher.fetch)
        await loader.load(tab, allowed: true)
        let reader = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))
        let view = NSHostingView(rootView: ReadingCompanionCard(companion: reader, tab: tab, icon: loader, permitsIcon: { _ in true }).frame(width: 420))
        view.frame = NSRect(x: 0, y: 0, width: 420, height: 90); view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0 && loader.image != nil)
        #expect(view.fittingSize.height <= 120)
    }
    @Test func untrustedImagesHaveStrictByteTypeAndDimensionBounds() {
        #expect(WebsiteIconLoader.decode(png()) != nil)
        #expect(WebsiteIconLoader.decode(png(width: 2049)) == nil)
        #expect(WebsiteIconLoader.decode(Data(repeating: 0, count: WebsiteIconPolicy.maximumBytes + 1)) == nil)
        #expect(WebsiteIconLoader.decode(Data("<svg><script>alert(1)</script></svg>".utf8)) == nil)
        #expect(WebsiteIconLoader.decode(Data("<html>login</html>".utf8)) == nil)
    }
}
