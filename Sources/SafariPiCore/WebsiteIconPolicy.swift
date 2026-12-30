import Foundation

/// Icons are decoration, never model context or a reason to contact an icon lookup service.
public enum WebsiteIconPolicy {
    public static let maximumBytes = 256 * 1024
    public static let maximumDimension = 2048
    public static let thumbnailDimension = 64

    private static let allowedRasterExtensions: Set<String> = [
        "png", "ico", "jpg", "jpeg", "gif", "webp"
    ]

    private static let twoPartPublicSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk",
        "com.cn", "org.cn", "net.cn", "edu.cn", "gov.cn",
        "co.jp", "ne.jp", "or.jp", "ac.jp",
        "com.hk", "edu.hk", "org.hk", "gov.hk",
        "com.tw", "org.tw", "edu.tw",
        "com.au", "org.au", "edu.au",
        "co.kr", "or.kr", "com.sg", "com.br", "co.in"
    ]

    private static let blockedIconLookupHosts: Set<String> = [
        "t0.gstatic.com", "t1.gstatic.com", "t2.gstatic.com", "t3.gstatic.com",
        "icons.duckduckgo.com", "logo.clearbit.com", "api.faviconkit.com", "icon.horse"
    ]

    private static let sensitiveQueryFragments: [String] = [
        "token", "secret", "password", "passwd", "auth", "signature", "sig",
        "credential", "session", "cookie", "user_id", "userid", "uid", "email",
        "code", "ticket", "nonce", "state", "key"
    ]

    public static func resourceURL(_ raw: String?, pageURL: String) -> URL? {
        guard CompanionPrivacy.canonicalURL(pageURL) != nil,
              let page = URLComponents(string: pageURL), page.scheme?.lowercased() == "https",
              let host = page.host?.lowercased(), page.port == nil || page.port == 443 else { return nil }
        let candidate = raw ?? "https://\(host)/favicon.ico"
        guard candidate.utf8.count <= 2048, CompanionPrivacy.canonicalURL(candidate) != nil,
              var icon = URLComponents(string: candidate), icon.scheme?.lowercased() == "https",
              icon.host?.lowercased() == host, (icon.port ?? 443) == 443,
              allowedRasterExtensions.contains(URL(string: candidate)?.pathExtension.lowercased() ?? ""),
              (icon.queryItems ?? []).allSatisfy({ item in
                  ["v", "version", "size"].contains(item.name.lowercased()) &&
                  (item.value ?? "").range(of: "^[A-Za-z0-9._-]{1,80}$", options: .regularExpression) != nil
              }) else { return nil }
        icon.fragment = nil
        return icon.url
    }

    /// Normalizes a raw host or URL into a privacy-checked lowercase site host (stripping www./m./mobile.).
    public static func normalizedSiteHost(from rawURLOrHost: String) -> String? {
        let trimmed = rawURLOrHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidateURL = trimmed.contains("://") ? trimmed : "https://\(trimmed)/"
        guard CompanionPrivacy.canonicalURL(candidateURL) != nil,
              let host = URLComponents(string: candidateURL)?.host?.lowercased(),
              !host.isEmpty else { return nil }
        for prefix in ["www.", "m.", "mobile."] {
            if host.hasPrefix(prefix), host.count > prefix.count + 3 {
                return String(host.dropFirst(prefix.count))
            }
        }
        return host
    }

    /// Extracts the registrable domain (eTLD+1) for safe same-site checks (e.g. static.zhihu.com -> zhihu.com).
    public static func registrableDomain(for rawHost: String) -> String {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return host }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        if labels.count >= 3, twoPartPublicSuffixes.contains(lastTwo) {
            return labels.suffix(3).joined(separator: ".")
        }
        return lastTwo
    }

    public static func isSameSiteHost(_ a: String, _ b: String) -> Bool {
        let la = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lb = b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !la.isEmpty, !lb.isEmpty else { return false }
        return registrableDomain(for: la) == registrableDomain(for: lb)
    }

    /// Validates a page-declared `<link rel="icon" / "apple-touch-icon">` URL for anonymous, cookie-free raster loading.
    /// Rejects third-party lookup services, SVGs, credentials, non-HTTPS, and sensitive query parameters.
    public static func safeDeclaredIconURL(_ raw: String, pageURL: String) -> URL? {
        guard CompanionPrivacy.canonicalURL(pageURL) != nil,
              let page = URLComponents(string: pageURL),
              page.scheme?.lowercased() == "https",
              let pageHost = page.host?.lowercased(),
              page.port == nil || page.port == 443 else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 2048,
              CompanionPrivacy.canonicalURL(trimmed) != nil,
              var icon = URLComponents(string: trimmed),
              icon.scheme?.lowercased() == "https",
              icon.user == nil, icon.password == nil,
              let iconHost = icon.host?.lowercased(), !iconHost.isEmpty,
              (icon.port ?? 443) == 443 else { return nil }
        if blockedIconLookupHosts.contains(iconHost) { return nil }
        if (iconHost == "google.com" || iconHost.hasSuffix(".google.com")) && icon.path.lowercased().contains("/s2/favicons") {
            return nil
        }
        let ext = URL(string: trimmed)?.pathExtension.lowercased() ?? ""
        if !ext.isEmpty && !allowedRasterExtensions.contains(ext) {
            return nil
        }
        let queryOK = (icon.queryItems ?? []).allSatisfy { item in
            let name = item.name.lowercased()
            let value = item.value ?? ""
            guard !name.isEmpty, value.utf8.count <= 120 else { return false }
            if sensitiveQueryFragments.contains(where: { name.contains($0) }) { return false }
            return true
        }
        guard queryOK else { return nil }
        // Accept same-origin, same-site static subdomains, or explicitly declared HTTPS asset hosts (e.g. site CDNs)
        // when fetched strictly without cookies or Referer.
        _ = pageHost
        icon.fragment = nil
        return icon.url
    }

    /// Returns safe first-party fallback icon URLs for a public HTTPS host or URL without revealing any page path.
    public static func hostFallbackURLs(for rawURLOrHost: String) -> [URL] {
        let trimmed = rawURLOrHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let probeURL = trimmed.contains("://") ? trimmed : "https://\(trimmed)/"
        guard CompanionPrivacy.canonicalURL(probeURL) != nil,
              let parsed = URLComponents(string: probeURL),
              parsed.scheme?.lowercased() == "https",
              let rawHost = parsed.host?.lowercased(), !rawHost.isEmpty,
              parsed.port == nil || parsed.port == 443 else { return [] }

        var hosts: [String] = [rawHost]
        let apex = registrableDomain(for: rawHost)
        if !rawHost.hasPrefix("www."), rawHost == apex {
            hosts.append("www.\(rawHost)")
        }
        if apex != rawHost, !hosts.contains(apex) {
            hosts.append(apex)
        }

        var result: [URL] = []
        var seen = Set<String>()
        func append(_ raw: String) {
            guard !seen.contains(raw),
                  CompanionPrivacy.canonicalURL(raw) != nil,
                  let url = URL(string: raw) else { return }
            seen.insert(raw)
            result.append(url)
        }

        for h in hosts {
            append("https://\(h)/favicon.ico")
            append("https://\(h)/apple-touch-icon.png")
        }
        return Array(result.prefix(4))
    }

    /// Permits only same-site HTTPS redirects (e.g. arxiv.org/favicon.ico -> static.arxiv.org/.../favicon.ico).
    public static func allowsRedirect(from source: URL, to target: URL) -> Bool {
        guard let srcComp = URLComponents(url: source, resolvingAgainstBaseURL: false),
              let dstComp = URLComponents(url: target, resolvingAgainstBaseURL: false),
              dstComp.scheme?.lowercased() == "https",
              dstComp.user == nil, dstComp.password == nil,
              (dstComp.port ?? 443) == 443,
              let srcHost = srcComp.host?.lowercased(),
              let dstHost = dstComp.host?.lowercased(),
              CompanionPrivacy.canonicalURL(target.absoluteString) != nil else { return false }
        return isSameSiteHost(srcHost, dstHost)
    }

    /// Deterministic crisp 1-character fallback label for a site host or conversation title.
    public static func monogramText(for hostOrTitle: String) -> String {
        let cleaned = normalizedSiteHost(from: hostOrTitle)
            ?? hostOrTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        for scalar in cleaned.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                return String(scalar).uppercased()
            }
        }
        return "W"
    }

    /// Deterministic calm hue in [0, 1) derived from a normalized site host.
    public static func monogramHue(for hostOrTitle: String) -> Double {
        let key = (normalizedSiteHost(from: hostOrTitle) ?? hostOrTitle).lowercased()
        var hash: UInt64 = 14695981039346656037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return Double(hash % 360) / 360.0
    }
}
