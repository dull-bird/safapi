import AppKit
import Combine
import CryptoKit
import Foundation
import ImageIO
import SafariPiCore
import SwiftUI

private enum SiteIconFetchError: Error {
    case http(Int)
    case mime
    case size
}

private final class SafeSiteIconRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var redirects = 0

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        let count = redirects
        redirects += 1
        lock.unlock()

        guard count < 2,
              let sourceURL = task.originalRequest?.url ?? task.currentRequest?.url,
              let targetURL = request.url,
              WebsiteIconPolicy.allowsRedirect(from: sourceURL, to: targetURL) else {
            completionHandler(nil)
            return
        }
        var sanitized = URLRequest(url: targetURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        sanitized.setValue("image/png,image/x-icon,image/*;q=0.5", forHTTPHeaderField: "Accept")
        completionHandler(sanitized)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        completionHandler(
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                ? .performDefaultHandling
                : .cancelAuthenticationChallenge,
            nil
        )
    }
}

struct CachedSiteIcon {
    let image: NSImage
    let backdrop: WebsiteIconBackdrop
    let updatedAt: Date
}

/// Host-keyed favicon store with safe local PNG thumbnail caching for the bookmark strip,
/// history popover, Safari tabs list, and active page header. Never calls third-party icon lookup APIs,
/// never sends cookies or Referer headers, and never writes to disk in ephemeral mode.
@MainActor
final class SiteIconStore: ObservableObject {
    @Published private(set) var revision: Int = 0

    private let cacheDirectory: URL
    private let isEphemeral: () -> Bool
    private let fetch: @Sendable (URL) async throws -> Data
    private var memoryCache: [String: CachedSiteIcon] = [:]
    private var negativeCache: [String: Date] = [:]
    private var inFlightHosts: Set<String> = []
    private let maxMemoryEntries = 96
    private let maxDiskEntries = 160
    private let negativeTTL: TimeInterval = 600

    init(
        cacheDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SafariPi/favicons", isDirectory: true),
        isEphemeral: @escaping () -> Bool = { false },
        fetch: @escaping @Sendable (URL) async throws -> Data = SiteIconStore.fetchRasterIcon
    ) {
        self.cacheDirectory = cacheDirectory
        self.isEphemeral = isEphemeral
        self.fetch = fetch
    }

    func cachedIcon(forHost rawHost: String?, pageURL: String? = nil) -> CachedSiteIcon? {
        guard let hostKey = normalizedKey(host: rawHost, pageURL: pageURL) else { return nil }
        if let hit = memoryCache[hostKey] {
            return hit
        }
        guard !isEphemeral() else { return nil }
        if let diskHit = loadFromDisk(hostKey: hostKey) {
            storeInMemory(diskHit, forKey: hostKey)
            return diskHit
        }
        return nil
    }

    func store(image: NSImage, backdrop: WebsiteIconBackdrop, forHost rawHost: String?, pageURL: String? = nil) {
        guard let hostKey = normalizedKey(host: rawHost, pageURL: pageURL) else { return }
        let entry = CachedSiteIcon(image: image, backdrop: backdrop, updatedAt: Date())
        storeInMemory(entry, forKey: hostKey)
        negativeCache.removeValue(forKey: hostKey)
        if !isEphemeral() {
            saveToDisk(image: image, hostKey: hostKey)
        }
        revision += 1
    }

    func clearTransient() {
        memoryCache.removeAll()
        negativeCache.removeAll()
        revision += 1
    }

    func ensureIcon(
        forHost rawHost: String?,
        pageURL: String? = nil,
        activeTab: TrackedTabInfo? = nil,
        bridge: (any ReadingObservationBridge)? = nil,
        allowPageProbe: Bool = false
    ) async {
        guard let hostKey = normalizedKey(host: rawHost, pageURL: pageURL) else { return }
        if cachedIcon(forHost: hostKey, pageURL: pageURL) != nil {
            return
        }
        if let deniedAt = negativeCache[hostKey], Date().timeIntervalSince(deniedAt) < negativeTTL {
            return
        }
        guard !inFlightHosts.contains(hostKey) else { return }
        inFlightHosts.insert(hostKey)
        defer { inFlightHosts.remove(hostKey) }

        var candidates: [URL] = []
        var seen = Set<String>()
        func addCandidate(_ url: URL?) {
            guard let url else { return }
            let key = url.absoluteString
            guard !seen.contains(key) else { return }
            seen.insert(key)
            candidates.append(url)
        }

        if allowPageProbe, let tab = activeTab, let bridge,
           CompanionPrivacy.canonicalURL(tab.url) != nil,
           normalizedKey(host: tab.host, pageURL: tab.url) == hostKey {
            if let meta = try? await bridge.pageOperation(tab: tab, request: ["operation": "favicon_candidates"]),
               let metaURL = meta["url"] as? String,
               CompanionPrivacy.sameDocumentURL(metaURL, tab.url) {
                for raw in (meta["icons"] as? [String] ?? []).prefix(12) {
                    addCandidate(WebsiteIconPolicy.safeDeclaredIconURL(raw, pageURL: tab.url))
                }
            }
        }

        for fallback in WebsiteIconPolicy.hostFallbackURLs(for: pageURL ?? rawHost ?? hostKey) {
            addCandidate(fallback)
        }

        guard !candidates.isEmpty else {
            negativeCache[hostKey] = Date()
            return
        }

        for url in candidates.prefix(5) {
            guard !Task.isCancelled else { return }
            if let data = try? await fetch(url),
               let decoded = WebsiteIconLoader.decodeWithBackdrop(data) {
                store(image: decoded.image, backdrop: decoded.backdrop, forHost: hostKey, pageURL: pageURL)
                return
            }
        }

        negativeCache[hostKey] = Date()
    }

    // MARK: - Private Helpers

    private func normalizedKey(host: String?, pageURL: String?) -> String? {
        if let pageURL, let key = WebsiteIconPolicy.normalizedSiteHost(from: pageURL) {
            return key
        }
        if let host, let key = WebsiteIconPolicy.normalizedSiteHost(from: host) {
            return key
        }
        return nil
    }

    private func storeInMemory(_ entry: CachedSiteIcon, forKey key: String) {
        if memoryCache.count >= maxMemoryEntries, memoryCache[key] == nil,
           let oldest = memoryCache.min(by: { $0.value.updatedAt < $1.value.updatedAt })?.key {
            memoryCache.removeValue(forKey: oldest)
        }
        memoryCache[key] = entry
    }

    private func diskFileURL(forKey hostKey: String) -> URL {
        let digest = SHA256.hash(data: Data(hostKey.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return cacheDirectory.appendingPathComponent(digest + ".png")
    }

    private func loadFromDisk(hostKey: String) -> CachedSiteIcon? {
        let path = diskFileURL(forKey: hostKey)
        guard FileManager.default.fileExists(atPath: path.path),
              let data = try? Data(contentsOf: path),
              let decoded = WebsiteIconLoader.decodeWithBackdrop(data) else {
            return nil
        }
        return CachedSiteIcon(image: decoded.image, backdrop: decoded.backdrop, updatedAt: Date())
    }

    private func saveToDisk(image: NSImage, hostKey: String) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutableData, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return }
        let pngData = mutableData as Data
        guard pngData.count <= WebsiteIconPolicy.maximumBytes else { return }

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let fileURL = diskFileURL(forKey: hostKey)
            try pngData.write(to: fileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            pruneDiskCacheIfNeeded()
        } catch {
            // Icon disk cache is strictly best-effort decoration.
        }
    }

    private func pruneDiskCacheIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), files.count > maxDiskEntries else { return }

        let sorted = files.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate < rDate
        }
        for stale in sorted.prefix(files.count - maxDiskEntries) {
            try? fm.removeItem(at: stale)
        }
    }

    nonisolated static func fetchRasterIcon(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 7
        let delegate = SafeSiteIconRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.setValue("image/png,image/x-icon,image/*;q=0.5", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw SiteIconFetchError.http(http.statusCode) }
        let mime = (http.mimeType ?? "").lowercased()
        let allowedMimes: Set<String> = [
            "image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp",
            "image/x-icon", "image/vnd.microsoft.icon", "image/ico", "application/octet-stream"
        ]
        guard allowedMimes.contains(mime) else { throw SiteIconFetchError.mime }
        guard response.expectedContentLength <= WebsiteIconPolicy.maximumBytes else { throw SiteIconFetchError.size }

        var data = Data()
        for try await byte in bytes {
            guard data.count < WebsiteIconPolicy.maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }
}

enum SiteIconKind: Equatable {
    case web(host: String?, pageURL: String?, fallbackTitle: String?)
    case tabGroup
    case standalone
}

/// Crisp, consistent 14-18pt website favicon badge with automatic contrasting backdrop
/// and calm deterministic monogram fallback when an icon is unavailable or offline.
struct SiteIconBadge: View {
    @ObservedObject var store: SiteIconStore
    let kind: SiteIconKind
    var size: CGFloat = 15
    var overrideImage: NSImage? = nil
    var overrideBackdrop: WebsiteIconBackdrop = .none
    var activeTab: TrackedTabInfo? = nil
    var bridge: (any ReadingObservationBridge)? = nil
    var allowPageProbe: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var cornerRadius: CGFloat { max(3, size * 0.24) }

    var body: some View {
        let _ = store.revision
        Group {
            switch kind {
            case .tabGroup:
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(SafaPiTheme.accent.opacity(0.14))
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: max(8, size * 0.56), weight: .semibold))
                        .foregroundStyle(SafaPiTheme.accent)
                }
            case .standalone:
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.secondary.opacity(0.14))
                    Image(systemName: "bubble.left.and.text.bubble.right")
                        .font(.system(size: max(8, size * 0.54), weight: .medium))
                        .foregroundStyle(.secondary)
                }
            case .web(let host, let pageURL, let fallbackTitle):
                if let image = overrideImage {
                    renderedImage(image, backdrop: overrideBackdrop)
                } else if let cached = store.cachedIcon(forHost: host, pageURL: pageURL) {
                    renderedImage(cached.image, backdrop: cached.backdrop)
                } else {
                    monogramBadge(host: host, pageURL: pageURL, fallbackTitle: fallbackTitle)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: fetchTaskID) {
            guard case .web(let host, let pageURL, _) = kind else { return }
            guard overrideImage == nil else { return }
            await store.ensureIcon(
                forHost: host,
                pageURL: pageURL,
                activeTab: activeTab,
                bridge: bridge,
                allowPageProbe: allowPageProbe
            )
        }
    }

    private var fetchTaskID: String {
        switch kind {
        case .web(let host, let pageURL, _):
            return "\(host ?? "")\n\(pageURL ?? "")\n\(allowPageProbe ? "1" : "0")"
        case .tabGroup:
            return "tabgroup"
        case .standalone:
            return "standalone"
        }
    }

    @ViewBuilder
    private func renderedImage(_ image: NSImage, backdrop: WebsiteIconBackdrop) -> some View {
        switch backdrop {
        case .light:
            ZStack {
                Color.white
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(1.25)
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
        case .dark:
            ZStack {
                Color(white: 0.16)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(1.25)
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.5)
            )
        case .none:
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                )
        }
    }

    @ViewBuilder
    private func monogramBadge(host: String?, pageURL: String?, fallbackTitle: String?) -> some View {
        let seed = host?.isEmpty == false ? host! : (pageURL ?? fallbackTitle ?? "")
        if seed.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                Image(systemName: "globe")
                    .font(.system(size: max(8, size * 0.60), weight: .medium))
                    .foregroundStyle(.secondary)
            }
        } else {
            let hue = WebsiteIconPolicy.monogramHue(for: seed)
            let letter = WebsiteIconPolicy.monogramText(for: seed)
            let isDark = colorScheme == .dark
            let bgColor = isDark
                ? Color(hue: hue, saturation: 0.45, brightness: 0.72).opacity(0.24)
                : Color(hue: hue, saturation: 0.44, brightness: 0.56).opacity(0.15)
            let fgColor = isDark
                ? Color(hue: hue, saturation: 0.34, brightness: 0.94)
                : Color(hue: hue, saturation: 0.62, brightness: 0.34)
            let strokeColor = isDark
                ? Color(hue: hue, saturation: 0.42, brightness: 0.78).opacity(0.30)
                : Color(hue: hue, saturation: 0.48, brightness: 0.48).opacity(0.22)
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(bgColor)
                Text(letter)
                    .font(.system(size: max(8.5, size * 0.58), weight: .semibold, design: .rounded))
                    .foregroundStyle(fgColor)
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(strokeColor, lineWidth: 0.5)
            )
        }
    }
}
