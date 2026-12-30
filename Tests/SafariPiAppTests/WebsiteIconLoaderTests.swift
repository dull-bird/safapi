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
    private func png(width: Int = 2, height: Int = 2, r: CGFloat = 0.1, g: CGFloat = 0.5, b: CGFloat = 0.9, a: CGFloat = 1, transparentCorners: Bool = false) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: r, green: g, blue: b, alpha: a))
        if transparentCorners {
            let insetX = max(1, width / 4), insetY = max(1, height / 4)
            context.fill(CGRect(x: insetX, y: insetY, width: max(1, width - insetX * 2), height: max(1, height - insetY * 2)))
        } else {
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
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
        #expect(loader.image == nil && loader.backdrop == .none && loader.pageURL == nil)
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
    @Test func transparentIconsSelectContrastingBackdrop() async {
        let darkLogo = WebsiteIconLoader.decodeWithBackdrop(png(width: 16, height: 16, r: 0.05, g: 0.05, b: 0.07, a: 1, transparentCorners: true))
        #expect(darkLogo?.backdrop == .light)
        let whiteLogo = WebsiteIconLoader.decodeWithBackdrop(png(width: 16, height: 16, r: 0.98, g: 0.98, b: 0.99, a: 1, transparentCorners: true))
        #expect(whiteLogo?.backdrop == .dark)
        let opaqueLogo = WebsiteIconLoader.decodeWithBackdrop(png(width: 16, height: 16, r: 0.1, g: 0.5, b: 0.9, a: 1, transparentCorners: false))
        #expect(opaqueLogo?.backdrop == WebsiteIconBackdrop.none)

        let bridge = IconBridgeFixture()
        let fetcher = IconFetchFixture(data: png(width: 16, height: 16, r: 0.05, g: 0.05, b: 0.07, a: 1, transparentCorners: true))
        let loader = WebsiteIconLoader(bridge: bridge, fetch: fetcher.fetch)
        await loader.load(tab, allowed: true)
        #expect(loader.backdrop == .light)
        loader.reset()
        #expect(loader.backdrop == .none)
    }

    @Test func siteIconStorePersistsPNGThumbnailsSafelyAndHonorsEphemeralMode() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-icons-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let bridge = IconBridgeFixture()
        let fetcher = IconFetchFixture(data: png(width: 16, height: 16, r: 0.2, g: 0.4, b: 0.8, a: 1))
        let store = SiteIconStore(cacheDirectory: dir, isEphemeral: { false }, fetch: fetcher.fetch)
        await store.ensureIcon(forHost: "example.com", pageURL: tab.url, activeTab: tab, bridge: bridge, allowPageProbe: true)
        #expect(store.cachedIcon(forHost: "www.example.com") != nil)
        #expect(bridge.requests == ["favicon_candidates"])
        #expect((await fetcher.urls).count == 1)

        // New instance loads straight from disk with 0600 permissions and zero network calls.
        let diskFiles = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(diskFiles.count == 1)
        let attrs = try FileManager.default.attributesOfItem(atPath: diskFiles[0].path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let fetcher2 = IconFetchFixture(data: png(), fails: true)
        let reloaded = SiteIconStore(cacheDirectory: dir, isEphemeral: { false }, fetch: fetcher2.fetch)
        #expect(reloaded.cachedIcon(forHost: "example.com") != nil)
        await reloaded.ensureIcon(forHost: "example.com")
        #expect((await fetcher2.urls).isEmpty)

        // Ephemeral store never writes to disk and skips sensitive hosts.
        let ephDir = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-icons-eph-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: ephDir) }
        let ephFetcher = IconFetchFixture(data: png(width: 16, height: 16))
        let ephStore = SiteIconStore(cacheDirectory: ephDir, isEphemeral: { true }, fetch: ephFetcher.fetch)
        await ephStore.ensureIcon(forHost: "mail.google.com", pageURL: "https://mail.google.com/mail/u/0")
        #expect((await ephFetcher.urls).isEmpty)
        await ephStore.ensureIcon(forHost: "example.org", pageURL: "https://example.org/docs")
        #expect(ephStore.cachedIcon(forHost: "example.org") != nil)
        #expect(!FileManager.default.fileExists(atPath: ephDir.path))
    }
}
