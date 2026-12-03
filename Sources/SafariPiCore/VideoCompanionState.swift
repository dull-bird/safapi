import Foundation

public enum VideoSite: String, Sendable {
    case bilibili = "哔哩哔哩", youtube = "YouTube", vimeo = "Vimeo", ted = "TED", course = "课程视频", generic = "视频"
    public static func detect(_ raw: String) -> Self? {
        guard let url = SafariBrowserPolicy.publicWebURL(raw), let host = url.host?.lowercased() else { return nil }
        func at(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if at("bilibili.com") {
            return url.path.range(of: #"^/video/BV[A-Za-z0-9]{10}/?$"#, options: .regularExpression) != nil ? .bilibili : nil
        }
        if at("youtube.com") {
            let watch = url.path == "/watch" && URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "v" && ($0.value ?? "").range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil }) == true
            let shorts = url.path.range(of: #"^/shorts/[A-Za-z0-9_-]{11}/?$"#, options: .regularExpression) != nil
            return watch || shorts ? .youtube : nil
        }
        if at("vimeo.com"), url.path.range(of: #"^/[0-9]+/?$"#, options: .regularExpression) != nil { return .vimeo }
        if at("ted.com"), url.path.hasPrefix("/talks/"), url.path.count > 7 { return .ted }
        return nil
    }
    /// Platform feeds must never acquire generic-player video context, even with reading permission.
    public static func isFeed(_ raw: String) -> Bool {
        guard let url = URL(string: raw), let host = url.host?.lowercased() else { return true }
        let platform = ["bilibili.com", "youtube.com", "youtu.be"].contains { host == $0 || host.hasSuffix("." + $0) }
        if platform { return detect(raw) == nil }
        return url.path.range(of: #"(?:^|/)(?:feed|feeds|home|following|follow|recommend|recommendations|preview)(?:/|$)"#, options: [.regularExpression, .caseInsensitive]) != nil || url.path == "/"
    }
    /// Search-result inline previews are not a primary video or an activation grant.
    public static func isSearchResults(_ raw: String) -> Bool {
        guard let url = SafariBrowserPolicy.publicWebURL(raw), let host = url.host?.lowercased() else { return false }
        if url.path.range(of: #"(?:^|/)(?:search|results)(?:/|$)"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        let domains = ["google.com", "google.com.hk", "google.com.tw", "google.co.uk", "google.co.jp", "google.ca", "google.de", "google.fr", "google.com.au", "google.co.in", "bing.com"]
        if domains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url.path == "/search" }
        return (host == "duckduckgo.com" || host.hasSuffix(".duckduckgo.com")) && url.path == "/"
    }
    public static func permitsDefaultProbe(_ raw: String) -> Bool {
        let site = detect(raw)
        return site == .bilibili || site == .youtube
    }

}

/// A current-document, RAM-only presentation model. Seeking backwards never retracts revealed
/// moments; seeking forwards is NOT evidence that the skipped segments have been watched.
public struct VideoCompanionState: Equatable, Sendable {
    public struct Point: Equatable, Sendable, Identifiable {
        public let id: String
        public let start: Double
        public let end: Double
        public let revealAt: Double
        public init(id: String, start: Double, end: Double, revealAt: Double) {
            self.id = id; self.start = start; self.end = end; self.revealAt = revealAt
        }
    }
    public struct Moment: Equatable, Sendable, Identifiable {
        public let id: String
        public let start: Double
        public let message: String
        public let source: String
        public init(id: String, start: Double, message: String, source: String) {
            self.id = id; self.start = start; self.message = message; self.source = source
        }
    }
    public private(set) var documentID = ""
    public private(set) var planID = ""
    public private(set) var points: [Point] = []
    public private(set) var moments: [Moment] = []
    public private(set) var mostRecentMomentID: String?
    public var mostRecentMoment: Moment? { moments.first { $0.id == mostRecentMomentID } }
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double?
    public private(set) var paused = true
    public init() {}

    @discardableResult public mutating func configure(documentID: String, planID: String, points: [Point]) -> Bool {
        guard !documentID.isEmpty, !planID.isEmpty, points.count <= 24,
              Set(points.map(\.id)).count == points.count,
              points.allSatisfy({ !$0.id.isEmpty && $0.id.count <= 80 && $0.start.isFinite && $0.end.isFinite && $0.revealAt.isFinite && $0.start >= 0 && $0.end >= $0.start && $0.end <= 1_000_000 && $0.revealAt >= $0.start && $0.revealAt <= $0.end }) else { return false }
        if self.documentID != documentID || self.planID != planID { self = Self() }
        self.documentID = documentID; self.planID = planID; self.points = points.sorted { $0.start < $1.start }
        return true
    }
    public mutating func progress(documentID: String, planID: String, time: Double, duration: Double?, paused: Bool) {
        guard self.documentID == documentID, self.planID == planID, time.isFinite, time >= 0, time <= 1_000_000 else { return }
        currentTime = time
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 && $0 <= 1_000_000 ? $0 : nil }
        self.paused = paused
    }
    @discardableResult public mutating func reveal(documentID: String, planID: String, id: String, reachedAt: Double, message: String, source: String) -> Bool {
        guard self.documentID == documentID, self.planID == planID,
              let point = points.first(where: { $0.id == id }), reachedAt.isFinite, reachedAt >= point.revealAt,
              reachedAt <= 1_000_000, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message.count <= 240, !moments.contains(where: { $0.id == id }) else { return false }
        moments.append(Moment(id: id, start: point.start, message: message, source: String(source.prefix(80))))
        moments.sort { $0.start < $1.start }
        mostRecentMomentID = id
        return true
    }
    public static func timestamp(_ seconds: Double) -> String {
        let value = Int(seconds.isFinite ? min(1_000_000, max(0, seconds)) : 0)
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
    }
}
