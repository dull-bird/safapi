import CryptoKit
import Foundation

/// Multi-level web identity for matching conversations across app restarts and dynamic websites:
/// 1) `pageKey`: normalized canonical URL (strips tracking/session noise, preserves semantic params).
/// 2) `siteHost`: normalized domain/site host for grouping dynamic web apps and SPAs.
public struct WebConversationIdentity: Equatable, Hashable, Codable, Sendable {
    public let pageKey: String
    public let siteHost: String
    public let displayHost: String

    public init(pageKey: String, siteHost: String, displayHost: String) {
        self.pageKey = pageKey
        self.siteHost = siteHost
        self.displayHost = displayHost
    }

    private static let trackingParams: Set<String> = [
        "fbclid", "gclid", "dclid", "msclkid", "yclid", "mc_cid", "mc_eid",
        "spm_id_from", "vd_source", "from_spmid", "buvid", "is_story_h5",
        "mid", "plat_id", "share_from", "share_medium", "share_plat",
        "share_session_id", "share_source", "share_tag", "timestamp", "unique_k",
        "up_id", "si", "feature", "pp", "t", "start", "index", "list",
        "ved", "ei", "oq", "gs_lcrp", "sclient", "sca_esv", "rlz", "uact",
        "aqs", "sourceid", "ie", "oe", "source", "ref", "ref_src", "ref_url",
        "s", "st", "se", "hs", "igshid", "trk", "trkcampaign", "_ga", "_gl"
    ]

    private static let sensitiveParamFragments: [String] = [
        "token", "auth", "secret", "password", "passwd", "key", "sig", "signature",
        "session", "cookie", "code", "ticket", "credential", "nonce", "state"
    ]

    public static func identify(_ rawURL: String) -> WebConversationIdentity? {
        guard CompanionPrivacy.canonicalURL(rawURL) != nil,
              let url = SafariBrowserPolicy.publicWebURL(rawURL),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let rawHost = components.host?.lowercased(), !rawHost.isEmpty else {
            return nil
        }

        let host = stripCommonSubdomainPrefix(rawHost)
        components.scheme = (components.scheme ?? "https").lowercased()
        components.host = rawHost
        components.fragment = nil
        if components.path.count > 1 && components.path.hasSuffix("/") {
            components.path.removeLast()
        } else if components.path.isEmpty {
            components.path = "/"
        }

        let semanticItems = filteredQueryItems(components.queryItems ?? [], host: host, path: components.path.lowercased())
        components.queryItems = semanticItems.isEmpty ? nil : semanticItems

        guard let normalized = components.string else { return nil }
        return WebConversationIdentity(
            pageKey: normalized,
            siteHost: host,
            displayHost: host
        )
    }

    public static func bindingKey(url: String?, nativeTabGroup: String?) -> String? {
        if let group = nativeTabGroup?.trimmingCharacters(in: .whitespacesAndNewlines), !group.isEmpty {
            return "tabgroup:" + group
        }
        if let url, let identity = identify(url) {
            return "page:" + identity.pageKey
        }
        return nil
    }

    public static func deterministicScopeID(forPageKey pageKey: String) -> String {
        var bytes = Array(SHA256.hash(data: Data(("safapi-web-page/1\n" + pageKey).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20).prefix(12))"
    }

    private static func stripCommonSubdomainPrefix(_ host: String) -> String {
        for prefix in ["www.", "m.", "mobile."] {
            if host.hasPrefix(prefix), host.count > prefix.count + 3 {
                return String(host.dropFirst(prefix.count))
            }
        }
        return host
    }

    private static func filteredQueryItems(_ items: [URLQueryItem], host: String, path: String) -> [URLQueryItem] {
        guard !items.isEmpty else { return [] }
        let allowlist: Set<String>?
        if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            allowlist = path == "/watch" ? ["v"] : (path == "/results" ? ["search_query"] : [])
        } else if host == "bilibili.com" || host.hasSuffix(".bilibili.com") {
            allowlist = path.hasPrefix("/video/") ? ["p"] : (path.contains("search") ? ["keyword"] : [])
        } else if host.hasPrefix("google.") || host == "bing.com" || host == "duckduckgo.com" || host == "search.brave.com" || host == "kagi.com" {
            allowlist = ["q", "query"]
        } else if host == "baidu.com" || host.hasSuffix(".baidu.com") {
            allowlist = ["wd", "word"]
        } else if (host == "github.com" || host == "arxiv.org") && path.contains("search") {
            allowlist = ["q", "query", "type"]
        } else if host == "openreview.net" || host == "news.ycombinator.com" {
            allowlist = ["id"]
        } else {
            allowlist = nil
        }

        var kept: [URLQueryItem] = []
        for item in items {
            let name = item.name.lowercased()
            let value = (item.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || value.isEmpty || value.count > 160 { continue }
            if name.hasPrefix("utm_") || trackingParams.contains(name) { continue }
            if sensitiveParamFragments.contains(where: { name.contains($0) }) { continue }
            if let allowlist {
                guard allowlist.contains(name) else { continue }
            }
            kept.append(URLQueryItem(name: name, value: value))
        }
        kept.sort { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
        return Array(kept.prefix(4))
    }
}
