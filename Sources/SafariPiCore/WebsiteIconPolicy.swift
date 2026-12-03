import Foundation

/// Icons are decoration, never model context or a reason to contact an icon lookup service.
public enum WebsiteIconPolicy {
    public static let maximumBytes = 256 * 1024
    public static let maximumDimension = 2048
    public static let thumbnailDimension = 64

    public static func resourceURL(_ raw: String?, pageURL: String) -> URL? {
        guard CompanionPrivacy.canonicalURL(pageURL) != nil,
              let page = URLComponents(string: pageURL), page.scheme?.lowercased() == "https",
              let host = page.host?.lowercased(), page.port == nil || page.port == 443 else { return nil }
        let candidate = raw ?? "https://\(host)/favicon.ico"
        guard candidate.utf8.count <= 2048, CompanionPrivacy.canonicalURL(candidate) != nil,
              var icon = URLComponents(string: candidate), icon.scheme?.lowercased() == "https",
              icon.host?.lowercased() == host, (icon.port ?? 443) == 443,
              ["png", "ico", "jpg", "jpeg", "gif", "webp"].contains(URL(string: candidate)?.pathExtension.lowercased() ?? ""),
              (icon.queryItems ?? []).allSatisfy({ item in
                  ["v", "version", "size"].contains(item.name.lowercased()) &&
                  (item.value ?? "").range(of: "^[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil
              }) else { return nil }
        icon.fragment = nil
        return icon.url
    }
}
