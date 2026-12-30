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

enum WebsiteIconBackdrop: Equatable, Sendable { case none, light, dark }

/// Only the currently permitted page. No disk cache, cookies, credentials, redirects, SVG or third-party lookup.
@MainActor final class WebsiteIconLoader: ObservableObject {
    enum Status: String { case idle, ready, unavailable }
    @Published private(set) var image: NSImage?
    @Published private(set) var backdrop: WebsiteIconBackdrop = .none
    @Published private(set) var pageURL: String?
    @Published private(set) var status = Status.idle
    private(set) var failure: String?
    private let bridge: any ReadingObservationBridge
    private let fetch: @Sendable (URL) async throws -> Data
    var onDecodedIcon: ((String, NSImage, WebsiteIconBackdrop) -> Void)?
    private var generation = UUID()
    private struct Cached { let image: NSImage?; let backdrop: WebsiteIconBackdrop; let date: Date; let failure: String? }
    private var cache: [URL: Cached] = [:]
    init(bridge: any ReadingObservationBridge, fetch: @escaping @Sendable (URL) async throws -> Data = WebsiteIconLoader.fetchImage) {
        self.bridge = bridge; self.fetch = fetch
    }
    func reset() {
        generation = UUID(); image = nil; backdrop = .none; pageURL = nil; status = .idle; failure = nil; cache.removeAll()
    }
    func load(_ tab: TrackedTabInfo?, allowed: Bool, mayContinue: @escaping @MainActor () -> Bool = { true }) async {
        let token = UUID(); generation = token; image = nil; backdrop = .none; pageURL = nil; status = .idle; failure = nil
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
                image = cached.image; backdrop = image == nil ? .none : cached.backdrop; failure = cached.failure; status = image == nil ? .unavailable : .ready
                if let img = cached.image {
                    onDecodedIcon?(tab.url, img, cached.backdrop)
                }
                return
            }
            // One GET, no retry or alternate URL after an error. A negative result is cached too.
            var result: NSImage?, decodedBackdrop = WebsiteIconBackdrop.none, reason: String?
            do {
                if let decoded = Self.decodeWithBackdrop(try await fetch(url)) {
                    result = decoded.image
                    decodedBackdrop = decoded.backdrop
                } else {
                    reason = "image_rejected"
                }
            }
            catch IconTransportError.http(let code) { reason = "http_\(code)" }
            catch IconTransportError.mime { reason = "mime_rejected" }
            catch IconTransportError.size { reason = "response_too_large" }
            catch let error as URLError { reason = "network_\(error.code.rawValue)" }
            catch { reason = "transport_error" }
            guard generation == token, !Task.isCancelled, mayContinue() else { return }
            if cache.count >= 32, cache[url] == nil, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key { cache.removeValue(forKey: oldest) }
            cache[url] = Cached(image: result, backdrop: decodedBackdrop, date: Date(), failure: reason)
            image = result; backdrop = decodedBackdrop; failure = reason; status = image == nil ? .unavailable : .ready
            if let result {
                onDecodedIcon?(tab.url, result, decodedBackdrop)
            }
        } catch {
            if generation == token, !Task.isCancelled { status = .unavailable; failure = "metadata_unavailable" }
        }
    }
    static func analyzeBackdrop(for cgImage: CGImage) -> WebsiteIconBackdrop {
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0 else { return .none }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let drew = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else { return false }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return .none }
        let total = width * height
        var transparentCount = 0
        var visibleCount = 0
        var luminanceSum = 0.0
        for i in stride(from: 0, to: total * 4, by: 4) {
            let a = pixels[i + 3]
            if a < 245 { transparentCount += 1 }
            if a >= 24 {
                let af = Double(a) / 255.0
                let r = min(1.0, Double(pixels[i]) / 255.0 / af)
                let g = min(1.0, Double(pixels[i + 1]) / 255.0 / af)
                let b = min(1.0, Double(pixels[i + 2]) / 255.0 / af)
                luminanceSum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                visibleCount += 1
            }
        }
        let cornerOffsets = [
            0,
            (width - 1) * 4,
            (height - 1) * bytesPerRow,
            (height - 1) * bytesPerRow + (width - 1) * 4,
        ]
        let hasTransparentCorner = cornerOffsets.contains { pixels[$0 + 3] < 245 }
        let transparentRatio = Double(transparentCount) / Double(total)
        guard transparentRatio >= 0.05 || hasTransparentCorner else { return .none }
        let meanLuminance = visibleCount > 0 ? luminanceSum / Double(visibleCount) : 0.0
        return (visibleCount > 0 && meanLuminance >= 0.82) ? .dark : .light
    }
    static func decodeWithBackdrop(_ data: Data) -> (image: NSImage, backdrop: WebsiteIconBackdrop)? {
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
        let backdrop = analyzeBackdrop(for: thumbnail)
        let image = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
        return (image, backdrop)
    }
    static func decode(_ data: Data) -> NSImage? {
        decodeWithBackdrop(data)?.image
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
