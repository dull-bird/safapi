import Foundation

public enum VideoSite: String, Sendable {
    case bilibili = "哔哩哔哩", youtube = "YouTube", vimeo = "Vimeo", ted = "TED", course = "课程视频", generic = "视频"

    public func displayName(for language: ResolvedAppLanguage) -> String {
        guard language == .en else { return rawValue }
        switch self {
        case .bilibili: return "Bilibili"
        case .youtube: return "YouTube"
        case .vimeo: return "Vimeo"
        case .ted: return "TED"
        case .course: return "Course Video"
        case .generic: return "Video"
        }
    }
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

public struct VideoSubtitleCue: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String
    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public struct VideoSubtitleChapter: Equatable, Sendable {
    public let start: Double
    public let text: String
    public init(start: Double, text: String) {
        self.start = start
        self.text = text
    }
}

public struct VideoSubtitleCache: Equatable, Sendable {
    public let documentID: String
    public let url: String
    public let title: String
    public let trackLabel: String
    public let cues: [VideoSubtitleCue]
    public let chapters: [VideoSubtitleChapter]

    public init(
        documentID: String,
        url: String,
        title: String,
        trackLabel: String,
        cues: [VideoSubtitleCue],
        chapters: [VideoSubtitleChapter]
    ) {
        self.documentID = documentID
        self.url = url
        self.title = title
        self.trackLabel = trackLabel
        self.cues = cues
        self.chapters = chapters
    }
}

public struct VideoChapterSection: Equatable, Sendable, Identifiable {
    public enum Source: String, Equatable, Sendable {
        case native
        case ai
    }

    public let id: String
    public let start: Double
    public let end: Double
    public let title: String
    public let summary: String
    public let source: Source

    public init(
        id: String,
        start: Double,
        end: Double,
        title: String,
        summary: String = "",
        source: Source
    ) {
        self.id = id
        self.start = start
        self.end = end
        self.title = title
        self.summary = summary
        self.source = source
    }

    public static func fromNativeChapters(
        _ chapters: [VideoSubtitleChapter],
        duration: Double?,
        language: ResolvedAppLanguage = .zh
    ) -> [VideoChapterSection] {
        let validDuration = duration.flatMap { $0.isFinite && $0 > 0 && $0 <= 1_000_000 ? $0 : nil }
        var cleaned: [(start: Double, title: String)] = []
        for row in chapters {
            guard row.start.isFinite, row.start >= 0, row.start <= 1_000_000 else { continue }
            if let validDuration, row.start >= validDuration { continue }
            let title = sanitize(row.text, maxLength: 28)
            guard !title.isEmpty else { continue }
            cleaned.append((row.start, title))
        }
        guard cleaned.count >= 2 else { return [] }
        cleaned.sort { $0.start < $1.start }

        var deduped: [(start: Double, title: String)] = []
        for item in cleaned {
            if let prev = deduped.last, item.start - prev.start < 1.0 {
                continue
            }
            deduped.append(item)
        }
        guard deduped.count >= 2 else { return [] }

        if deduped[0].start <= 12 {
            deduped[0].start = 0
        } else {
            let introTitle = language == .en ? "Intro" : "开场"
            deduped.insert((0, introTitle), at: 0)
        }

        let limited = Array(deduped.prefix(12))
        let tailEnd = validDuration ?? (limited.last!.start + 30)
        var sections: [VideoChapterSection] = []
        for index in limited.indices {
            let start = limited[index].start
            let rawNext = index + 1 < limited.count ? limited[index + 1].start : tailEnd
            let end = max(start + 1, validDuration.map { min($0, rawNext) } ?? rawNext)
            sections.append(VideoChapterSection(
                id: "native_\(index)_\(Int(start.rounded()))",
                start: start,
                end: end,
                title: limited[index].title,
                summary: "",
                source: .native
            ))
        }
        return sections
    }

    public static func validated(
        _ raw: [VideoChapterSection],
        duration: Double?
    ) -> [VideoChapterSection] {
        let validDuration = duration.flatMap { $0.isFinite && $0 > 0 && $0 <= 1_000_000 ? $0 : nil }
        var candidates: [VideoChapterSection] = []
        for item in raw {
            guard item.start.isFinite, item.start >= 0, item.start <= 1_000_000 else { continue }
            if let validDuration, item.start >= validDuration { continue }
            let title = sanitize(item.title, maxLength: 28)
            guard !title.isEmpty else { continue }
            let summary = sanitize(item.summary, maxLength: 90)
            candidates.append(VideoChapterSection(
                id: item.id,
                start: item.start,
                end: item.end,
                title: title,
                summary: summary,
                source: item.source
            ))
        }
        candidates.sort { $0.start < $1.start }
        guard !candidates.isEmpty else { return [] }

        if candidates[0].start <= 12 {
            let first = candidates[0]
            candidates[0] = VideoChapterSection(
                id: first.id,
                start: 0,
                end: first.end,
                title: first.title,
                summary: first.summary,
                source: first.source
            )
        }

        let minGap: Double
        if let validDuration {
            minGap = validDuration < 60 ? 3.0 : (validDuration < 180 ? 8.0 : 20.0)
        } else {
            minGap = 8.0
        }

        var spaced: [VideoChapterSection] = []
        for item in candidates {
            if let prev = spaced.last, item.start - prev.start < minGap {
                continue
            }
            spaced.append(item)
            if spaced.count >= 12 { break }
        }

        let minCount = (validDuration != nil && validDuration! < 90) ? 1 : 2
        guard spaced.count >= minCount else { return [] }

        let fallbackEnd = max(validDuration ?? 0, spaced.last!.end, spaced.last!.start + 30)
        var resolved: [VideoChapterSection] = []
        for index in spaced.indices {
            let item = spaced[index]
            let rawNext = index + 1 < spaced.count ? spaced[index + 1].start : fallbackEnd
            let end = max(item.start + 1, validDuration.map { min($0, rawNext) } ?? rawNext)
            let cleanID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            resolved.append(VideoChapterSection(
                id: cleanID.isEmpty ? "\(item.source.rawValue)_\(index)_\(Int(item.start.rounded()))" : String(cleanID.prefix(64)),
                start: item.start,
                end: end,
                title: item.title,
                summary: item.summary,
                source: item.source
            ))
        }
        return resolved
    }

    public static func activeChapter(in chapters: [VideoChapterSection], at time: Double) -> VideoChapterSection? {
        guard !chapters.isEmpty else { return nil }
        guard time.isFinite, time >= 0 else { return chapters.first }
        if let containing = chapters.first(where: { time >= $0.start && time < $0.end }) {
            return containing
        }
        return chapters.last(where: { $0.start <= time }) ?? chapters.first
    }

    private static func sanitize(_ text: String, maxLength: Int) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\u{00B7}", with: " ")
            .replacingOccurrences(of: "\u{2022}", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count > maxLength else { return cleaned }
        return String(cleaned.prefix(maxLength))
    }
}

public enum VideoSubtitleExport {
    public enum Format: String, CaseIterable, Identifiable, Sendable {
        case timestampedMarkdown
        case plainText
        case srt

        public var id: String { rawValue }

        public static func from(raw: String?) -> Format {
            guard let raw, let parsed = Format(rawValue: raw) else { return .timestampedMarkdown }
            return parsed
        }

        public func shortLabel(for language: ResolvedAppLanguage) -> String {
            switch self {
            case .timestampedMarkdown:
                return "Markdown"
            case .plainText:
                return language == .en ? "Plain Text" : "纯文本"
            case .srt:
                return "SRT"
            }
        }

        public func menuLabel(for language: ResolvedAppLanguage) -> String {
            switch self {
            case .timestampedMarkdown:
                return language == .en ? "Markdown (Timestamps + Agent)" : "带时间戳 Markdown (Agent 格式)"
            case .plainText:
                return language == .en ? "Plain Text Paragraphs" : "纯文本段落"
            case .srt:
                return language == .en ? "SRT Subtitles" : "SRT 字幕"
            }
        }

        public var fileExtension: String {
            switch self {
            case .timestampedMarkdown: return "md"
            case .plainText: return "txt"
            case .srt: return "srt"
            }
        }
    }

    public static func srtTimestamp(_ seconds: Double) -> String {
        let clamped = seconds.isFinite ? min(359_999.999, max(0, seconds)) : 0
        let totalMs = Int((clamped * 1000.0).rounded())
        let ms = totalMs % 1000
        let totalSec = totalMs / 1000
        let s = totalSec % 60
        let m = (totalSec / 60) % 60
        let h = totalSec / 3600
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    public static func format(
        title: String,
        url: String,
        trackLabel: String = "",
        cues: [VideoSubtitleCue],
        chapters: [VideoSubtitleChapter] = [],
        format: Format
    ) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTrack = trackLabel.trimmingCharacters(in: .whitespacesAndNewlines)

        switch format {
        case .srt:
            return cues.enumerated().map { index, cue in
                let end = max(cue.start + 0.5, cue.end)
                return "\(index + 1)\n\(srtTimestamp(cue.start)) --> \(srtTimestamp(end))\n\(cue.text)"
            }.joined(separator: "\n\n")

        case .plainText:
            var out: [String] = []
            if !cleanTitle.isEmpty { out.append("# \(cleanTitle)") }
            if !cleanURL.isEmpty { out.append("Source: \(cleanURL)") }
            if !cues.isEmpty {
                out.append(joinParagraphs(cues))
            }
            return out.joined(separator: "\n\n")

        case .timestampedMarkdown:
            var lines: [String] = []
            if !cleanTitle.isEmpty { lines.append("# \(cleanTitle)") }
            if !cleanURL.isEmpty { lines.append("Source: \(cleanURL)") }
            if !cleanTrack.isEmpty {
                lines.append("Track: \(cleanTrack) (\(cues.count) lines)")
            } else {
                lines.append("Lines: \(cues.count)")
            }
            if !chapters.isEmpty {
                lines.append("")
                lines.append("## Chapters")
                for chapter in chapters {
                    lines.append("- [\(VideoCompanionState.timestamp(chapter.start))] \(chapter.text)")
                }
            }
            if !cues.isEmpty {
                lines.append("")
                lines.append("## Transcript")
                for cue in cues {
                    lines.append("[\(VideoCompanionState.timestamp(cue.start))] \(cue.text)")
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    private static func joinParagraphs(_ cues: [VideoSubtitleCue]) -> String {
        var paragraphs: [String] = []
        var buffer = ""
        var previousEnd: Double?
        for cue in cues {
            let piece = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            let longGap = previousEnd.map { cue.start - $0 >= 12.0 } ?? false
            let shouldBreak = longGap || (buffer.count >= 380 && endsSentence(buffer))
            if shouldBreak, !buffer.isEmpty {
                paragraphs.append(buffer)
                buffer = ""
            }
            if buffer.isEmpty {
                buffer = piece
            } else if needsSpaceBetween(buffer, piece) {
                buffer += " " + piece
            } else {
                buffer += piece
            }
            previousEnd = cue.end
        }
        if !buffer.isEmpty { paragraphs.append(buffer) }
        return paragraphs.joined(separator: "\n\n")
    }

    public static func sampledTranscriptForChapters(
        cues: [VideoSubtitleCue],
        duration: Double?,
        maxChars: Int = 9000
    ) -> (text: String, isComplete: Bool) {
        let limit = max(400, maxChars)
        let validCues = cues.compactMap { cue -> (start: Double, end: Double, text: String)? in
            guard cue.start.isFinite, cue.start >= 0 else { return nil }
            let clean = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let end = cue.end.isFinite && cue.end >= cue.start ? cue.end : cue.start
            return (cue.start, end, clean)
        }
        guard !validCues.isEmpty else { return ("", true) }

        let allLines = validCues.map { "[\(VideoCompanionState.timestamp($0.start))] \($0.text)" }
        let full = allLines.joined(separator: "\n")
        if full.count <= limit {
            return (full, true)
        }

        let validDuration = duration.flatMap { $0.isFinite && $0 > 0 && $0 <= 1_000_000 ? $0 : nil }
        let totalSpan = max(validDuration ?? 0, validCues.last!.end, validCues.first!.start + 1)
        let maxBucketsForLimit = max(6, limit / 120)
        let bucketCount = min(maxBucketsForLimit, min(42, max(8, Int(totalSpan / 45.0))))
        let bucketWidth = totalSpan / Double(bucketCount)

        var buckets = Array(repeating: [(start: Double, text: String)](), count: bucketCount)
        for cue in validCues {
            let rawIdx = Int(cue.start / max(0.001, bucketWidth))
            let idx = min(bucketCount - 1, max(0, rawIdx))
            buckets[idx].append((cue.start, cue.text))
        }

        let nonEmptyIndices = buckets.indices.filter { !buckets[$0].isEmpty }
        guard !nonEmptyIndices.isEmpty else {
            return (String(full.prefix(limit)), false)
        }

        let perBucketBudget = max(40, (limit - nonEmptyIndices.count) / nonEmptyIndices.count)
        var pickedLines: [String] = []
        var totalUsed = 0

        for (offset, idx) in nonEmptyIndices.enumerated() {
            let remainingBuckets = nonEmptyIndices.count - offset
            let remainingTotal = limit - totalUsed
            let dynamicBudget = min(perBucketBudget, max(40, remainingTotal / max(1, remainingBuckets)))
            var bucketUsed = 0
            for cue in buckets[idx] {
                let rawLine = "[\(VideoCompanionState.timestamp(cue.start))] \(cue.text)"
                let line = (bucketUsed == 0 && rawLine.count > dynamicBudget)
                    ? String(rawLine.prefix(max(24, dynamicBudget)))
                    : rawLine
                let addition = line.count + (pickedLines.isEmpty ? 0 : 1)
                if totalUsed + addition > limit { break }
                if bucketUsed > 0 && bucketUsed + addition > dynamicBudget { break }
                pickedLines.append(line)
                totalUsed += addition
                bucketUsed += addition
                if line.count < rawLine.count { break }
            }
            if totalUsed >= limit { break }
        }

        if pickedLines.isEmpty {
            let first = allLines[0]
            return (String(first.prefix(limit)), false)
        }
        return (pickedLines.joined(separator: "\n"), false)
    }

    private static func endsSentence(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        return ".!?。！？".contains(last)
    }

    private static func needsSpaceBetween(_ left: String, _ right: String) -> Bool {
        guard let a = left.unicodeScalars.last, let b = right.unicodeScalars.first else { return false }
        return a.isASCII && b.isASCII
    }
}
