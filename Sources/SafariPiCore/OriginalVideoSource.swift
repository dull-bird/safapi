import Foundation

/// Deterministic provenance, not a fuzzy claim that two uploads have identical content/timing.
public enum OriginalVideoSourcePolicy {
    public static func youtubeURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4_000, let url = SafariBrowserPolicy.publicWebURL(raw),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.port == nil || parts.port == 443 else { return nil }
        let host = (parts.host ?? "").lowercased()
        let segments = parts.path.split(separator: "/").map(String.init)
        let id: String
        if host == "youtu.be", segments.count == 1 { id = segments[0] }
        else if ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"].contains(host) {
            if parts.path == "/watch" {
                let ids = (parts.queryItems ?? []).filter { $0.name == "v" }
                guard ids.count == 1, let value = ids.first?.value else { return nil }; id = value
            } else if segments.count == 2, ["shorts", "embed"].contains(segments[0]) { id = segments[1] }
            else { return nil }
        } else { return nil }
        guard id.utf8.count == 11, id.unicodeScalars.allSatisfy({ scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value) ||
            (48...57).contains(scalar.value) || scalar == "_" || scalar == "-"
        }) else { return nil }
        return URL(string: "https://www.youtube.com/watch?v=" + id)
    }

    public static func linkedURLs(description: String, links: [String]) -> [URL] {
        let source = String(description.prefix(16_000))
        let regex = try! NSRegularExpression(pattern: #"https?://[^\s<>"']+"#, options: [.caseInsensitive])
        let range = NSRange(source.startIndex..., in: source)
        let textLinks = regex.matches(in: source, range: range).prefix(32).compactMap { match -> String? in
            guard let range = Range(match.range, in: source) else { return nil }
            return String(source[range]).trimmingCharacters(in: CharacterSet(charactersIn: "，。；、）】》)];,."))
        }
        var seen = Set<String>(), result: [URL] = []
        for raw in links.prefix(32) + textLinks {
            guard let url = youtubeURL(raw), seen.insert(url.absoluteString).inserted else { continue }
            result.append(url)
            if result.count == 3 { break }
        }
        return result
    }

    /// Only the public video title, never transcript, comments, history or private profile.
    public static func searchQuery(title: String) -> String? {
        let clean = title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        return String(clean.prefix(160)) + " YouTube original video"
    }
}
