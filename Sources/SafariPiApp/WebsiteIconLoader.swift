import AppKit
import Combine
import Foundation
import ImageIO
import SafariPiCore

private enum IconTransportError: Error { case http(Int), mime, size }

private final class IconTransportDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

/// Only the currently permitted page. No disk cache, cookies, credentials, redirects, SVG or third-party lookup.
@MainActor final class WebsiteIconLoader: ObservableObject {
    enum Status: String { case idle, ready, unavailable }
    @Published private(set) var image: NSImage?
    @Published private(set) var pageURL: String?
    @Published private(set) var status = Status.idle
    private(set) var failure: String?
    private let bridge: any ReadingObservationBridge
    private let fetch: @Sendable (URL) async throws -> Data
    private var generation = UUID()
    private struct Cached { let image: NSImage?; let date: Date; let failure: String? }
    private var cache: [URL: Cached] = [:]
    init(bridge: any ReadingObservationBridge, fetch: @escaping @Sendable (URL) async throws -> Data = WebsiteIconLoader.fetchImage) {
        self.bridge = bridge; self.fetch = fetch
    }
    func reset() {
        generation = UUID(); image = nil; pageURL = nil; status = .idle; failure = nil; cache.removeAll()
    }
    func load(_ tab: TrackedTabInfo?, allowed: Bool, mayContinue: @escaping @MainActor () -> Bool = { true }) async {
        let token = UUID(); generation = token; image = nil; pageURL = nil; status = .idle; failure = nil
        guard allowed, let tab, WebsiteIconPolicy.resourceURL(nil, pageURL: tab.url) != nil, mayContinue(), !Task.isCancelled else {
            cache.removeAll(); return
        }
        pageURL = tab.url
        do {
            let metadata = try await bridge.pageOperation(tab: tab, request: ["operation": "favicon_metadata"])
            guard generation == token, !Task.isCancelled, mayContinue(), metadata["url"] as? String == tab.url else { return }
            let candidates = Array((metadata["icons"] as? [String] ?? []).prefix(16))
            guard let url = candidates.lazy.compactMap({ WebsiteIconPolicy.resourceURL($0, pageURL: tab.url) }).first ?? WebsiteIconPolicy.resourceURL(nil, pageURL: tab.url) else { status = .unavailable; return }
            if let cached = cache[url], Date().timeIntervalSince(cached.date) < 600 {
                image = cached.image; failure = cached.failure; status = image == nil ? .unavailable : .ready; return
            }
            // One GET, no retry or alternate URL after an error. A negative result is cached too.
            var result: NSImage?, reason: String?
            do { result = Self.decode(try await fetch(url)); if result == nil { reason = "image_rejected" } }
            catch IconTransportError.http(let code) { reason = "http_\(code)" }
            catch IconTransportError.mime { reason = "mime_rejected" }
            catch IconTransportError.size { reason = "response_too_large" }
            catch let error as URLError { reason = "network_\(error.code.rawValue)" }
            catch { reason = "transport_error" }
            guard generation == token, !Task.isCancelled, mayContinue() else { return }
            if cache.count >= 32, cache[url] == nil, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key { cache.removeValue(forKey: oldest) }
            cache[url] = Cached(image: result, date: Date(), failure: reason)
            image = result; failure = reason; status = image == nil ? .unavailable : .ready
        } catch {
            if generation == token, !Task.isCancelled { status = .unavailable; failure = "metadata_unavailable" }
        }
    }
    static func decode(_ data: Data) -> NSImage? {
        guard !data.isEmpty, data.count <= WebsiteIconPolicy.maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              ["public.png", "public.jpeg", "com.microsoft.ico", "com.compuserve.gif", "org.webmproject.webp"].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= WebsiteIconPolicy.maximumDimension, height <= WebsiteIconPolicy.maximumDimension,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: WebsiteIconPolicy.thumbnailDimension,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }
    nonisolated static func fetchImage(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil; config.urlCache = nil
        config.httpShouldSetCookies = false; config.timeoutIntervalForRequest = 5; config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config, delegate: IconTransportDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.setValue("image/png,image/x-icon,image/*;q=0.5", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw IconTransportError.http(http.statusCode) }
        guard ["image/png", "image/jpeg", "image/gif", "image/webp", "image/x-icon", "image/vnd.microsoft.icon", "application/octet-stream"].contains(http.mimeType ?? "") else { throw IconTransportError.mime }
        guard response.expectedContentLength <= WebsiteIconPolicy.maximumBytes else { throw IconTransportError.size }
        var data = Data()
        for try await byte in bytes {
            guard data.count < WebsiteIconPolicy.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
}
