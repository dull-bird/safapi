import Foundation
import SafariPiCore

/// Explicit current-page favicon check. Reads head links only, never body/selection/fields or model context.
@MainActor func runFaviconSelfTest() async -> Int32 {
    do {
        let bridge = AppleEventsSafariBridge()
        let meta = try await bridge.fetchActiveTabMetadata()
        guard WebsiteIconPolicy.resourceURL(nil, pageURL: meta.url) != nil else {
            fputs("FAVICON_UNAVAILABLE sensitive, insecure or unsupported page\n", stderr); return 2
        }
        let tab = TrackedTabInfo(id: meta.id, windowId: meta.windowId, tabIndex: meta.tabIndex, title: meta.title, url: meta.url, host: URL(string: meta.url)?.host ?? "", isActive: true)
        if CommandLine.arguments.contains("--metadata-only") {
            let value = try await bridge.pageOperation(tab: tab, request: ["operation": "favicon_metadata"])
            let icons = value["icons"] as? [String] ?? []
            let accepted = icons.compactMap { WebsiteIconPolicy.resourceURL($0, pageURL: tab.url) }
            print("FAVICON_METADATA host=\(tab.host) sameOriginCandidates=\(icons.count) acceptedRasterCandidates=\(accepted.count) sourceMatched=\(value["url"] as? String == tab.url) networkCalled=false modelCalled=false")
            return 0
        }
        let loader = WebsiteIconLoader(bridge: bridge)
        await loader.load(tab, allowed: true)
        guard let image = loader.image, loader.status == .ready else {
            fputs("FAVICON_UNAVAILABLE category=\(loader.failure ?? "no_image") no retry, fallback fetch or model call\n", stderr); return 2
        }
        print("FAVICON_OK host=\(tab.host) thumbnail=\(Int(image.size.width))x\(Int(image.size.height)) modelCalled=false")
        return 0
    } catch {
        // Do not log raw network/AppleEvents errors that might contain a private URL.
        fputs("FAVICON_BLOCKED native current-page metadata unavailable; no alternate route attempted\n", stderr)
        return 1
    }
}
