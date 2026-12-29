import Foundation

/// Canvas-local CSS pixel rectangle (origin top-left of the target `<canvas>` element).
public struct CanvasCSSRect: Equatable, Hashable, Codable, Sendable {
    public let left: Double
    public let top: Double
    public let width: Double
    public let height: Double

    public var right: Double { left + width }
    public var bottom: Double { top + height }
    public var midX: Double { left + width * 0.5 }
    public var midY: Double { top + height * 0.5 }
    public var isValid: Bool {
        left.isFinite && top.isFinite && width.isFinite && height.isFinite && width > 0.5 && height > 0.5
    }

    public init(left: Double, top: Double, width: Double, height: Double) {
        self.left = left
        self.top = top
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public func union(_ other: CanvasCSSRect) -> CanvasCSSRect {
        let minL = min(left, other.left)
        let minT = min(top, other.top)
        let maxR = max(right, other.right)
        let maxB = max(bottom, other.bottom)
        return CanvasCSSRect(left: minL, top: minT, width: maxR - minL, height: maxB - minT)
    }

    public func expandedVertically(by pad: Double, maxHeight: Double) -> CanvasCSSRect {
        let newTop = max(0, top - pad)
        let newBottom = min(maxHeight > 0 ? maxHeight : bottom + pad, bottom + pad)
        return CanvasCSSRect(left: left, top: newTop, width: width, height: max(height, newBottom - newTop))
    }

    public func toDictionary() -> [String: Double] {
        [
            "left": (left * 10).rounded() / 10,
            "top": (top * 10).rounded() / 10,
            "width": (width * 10).rounded() / 10,
            "height": (height * 10).rounded() / 10,
        ]
    }
}

/// Raw OCR line observation mapped to canvas-local CSS pixels (top-left origin).
public struct CanvasOCRLineInput: Equatable, Sendable {
    public let text: String
    public let rect: CanvasCSSRect
    public let charRects: [CanvasCSSRect]

    public init(text: String, rect: CanvasCSSRect, charRects: [CanvasCSSRect] = []) {
        self.text = text
        self.rect = rect
        self.charRects = charRects
    }
}

/// Geometry and raw OCR lines extracted from one visible `<canvas>` surface.
public struct CanvasOCRSurfaceLines: Equatable, Sendable {
    public let surfaceId: String
    public let index: Int
    public let canvasWidth: Double
    public let canvasHeight: Double
    public let clipInCanvas: CanvasCSSRect
    public let viewportRect: CanvasCSSRect
    public let lines: [CanvasOCRLineInput]

    public init(
        surfaceId: String,
        index: Int,
        canvasWidth: Double,
        canvasHeight: Double,
        clipInCanvas: CanvasCSSRect,
        viewportRect: CanvasCSSRect,
        lines: [CanvasOCRLineInput]
    ) {
        self.surfaceId = surfaceId
        self.index = index
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.clipInCanvas = clipInCanvas
        self.viewportRect = viewportRect
        self.lines = lines
    }
}

/// Normalized physical line with guaranteed 1:1 per-character canvas-local CSS rects.
public struct CanvasOCRLine: Equatable, Sendable {
    public let text: String
    public let rect: CanvasCSSRect
    public let charRects: [CanvasCSSRect]

    public init(text: String, rect: CanvasCSSRect, charRects: [CanvasCSSRect]) {
        self.text = text
        self.rect = rect
        self.charRects = charRects
    }
}

/// Reconstructed reading paragraph anchored to one `<canvas>` surface.
public struct CanvasOCRParagraph: Equatable, Sendable {
    public let elementId: String
    public let surfaceId: String
    public let canvasWidth: Double
    public let canvasHeight: Double
    public let kind: String
    public let text: String
    public let lines: [CanvasOCRLine]
    public let boundingRect: CanvasCSSRect

    public init(
        elementId: String,
        surfaceId: String,
        canvasWidth: Double,
        canvasHeight: Double,
        kind: String,
        text: String,
        lines: [CanvasOCRLine],
        boundingRect: CanvasCSSRect
    ) {
        self.elementId = elementId
        self.surfaceId = surfaceId
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.kind = kind
        self.text = text
        self.lines = lines
        self.boundingRect = boundingRect
    }
}

/// Pure, deterministic layout reconstruction and quote-to-rect matching for Canvas e-book OCR.
public enum CanvasOCRLayout {
    public static let maxParagraphs = 120
    public static let maxParagraphChars = 2400

    /// Converts Vision normalized coordinates (origin bottom-left, [0, 1]) into canvas-local CSS pixels.
    public static func visionNormalizedToCanvasCSS(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        clipInCanvas: CanvasCSSRect
    ) -> CanvasCSSRect {
        let nx = max(0.0, min(1.0, x))
        let ny = max(0.0, min(1.0, 1.0 - (y + height)))
        let nw = max(0.0, min(1.0 - nx, width))
        let nh = max(0.0, min(1.0 - ny, height))
        return CanvasCSSRect(
            left: clipInCanvas.left + nx * clipInCanvas.width,
            top: clipInCanvas.top + ny * clipInCanvas.height,
            width: nw * clipInCanvas.width,
            height: nh * clipInCanvas.height
        )
    }

    /// Reconstructs ordered reading paragraphs across one or more visible `<canvas>` surfaces.
    public static func reconstructParagraphs(from surfaces: [CanvasOCRSurfaceLines]) -> [CanvasOCRParagraph] {
        let orderedSurfaces = orderSurfacesForReading(surfaces)
        var paragraphs: [CanvasOCRParagraph] = []
        var sequence = 0

        for surface in orderedSurfaces {
            guard !surface.lines.isEmpty else { continue }
            let normalized = normalizeLines(surface.lines, clip: surface.clipInCanvas)
            guard !normalized.isEmpty else { continue }

            let columns = splitIntoColumnsIfNeeded(normalized, clip: surface.clipInCanvas)
            for columnLines in columns {
                let mergedLines = mergeSameRowLines(columnLines)
                let clustered = clusterLinesIntoParagraphs(mergedLines)
                for group in clustered {
                    guard paragraphs.count < maxParagraphs else { break }
                    let (joinedText, kind) = joinParagraphTextAndClassify(group, referenceHeight: medianLineHeight(mergedLines))
                    let trimmed = joinedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.count >= 2 else { continue }
                    guard let firstRect = group.first?.rect else { continue }
                    let unionRect = group.dropFirst().reduce(firstRect) { $0.union($1.rect) }
                    sequence += 1
                    paragraphs.append(CanvasOCRParagraph(
                        elementId: "canvas_p\(sequence)",
                        surfaceId: surface.surfaceId,
                        canvasWidth: surface.canvasWidth,
                        canvasHeight: surface.canvasHeight,
                        kind: kind,
                        text: String(trimmed.prefix(maxParagraphChars)),
                        lines: group,
                        boundingRect: unionRect
                    ))
                }
            }
        }
        return paragraphs
    }

    /// Matches a quote inside an OCR paragraph and returns per-line canvas-local CSS highlight rectangles.
    public static func matchQuoteRects(in paragraph: CanvasOCRParagraph, quote rawQuote: String) -> [CanvasCSSRect]? {
        let needle = collapseWhitespace(rawQuote)
        guard needle.count >= 4 else { return nil }

        // Build character-level correspondence table matching `joinParagraphText`.
        struct MappedChar {
            let ch: Character
            let lineIndex: Int
            let charIndex: Int?
        }

        var mapped: [MappedChar] = []
        var prevSpace = true
        for (lineIdx, line) in paragraph.lines.enumerated() {
            if lineIdx > 0, let prevLine = paragraph.lines[safe: lineIdx - 1] {
                if needsJoinSpace(between: prevLine.text, and: line.text) && !prevSpace {
                    mapped.append(MappedChar(ch: " ", lineIndex: lineIdx, charIndex: nil))
                    prevSpace = true
                }
            }
            for (charIdx, ch) in line.text.enumerated() {
                if ch.isWhitespace {
                    if !prevSpace {
                        mapped.append(MappedChar(ch: " ", lineIndex: lineIdx, charIndex: charIdx))
                        prevSpace = true
                    }
                } else {
                    mapped.append(MappedChar(ch: ch, lineIndex: lineIdx, charIndex: charIdx))
                    prevSpace = false
                }
            }
        }
        while mapped.last?.ch == " " { mapped.removeLast() }
        guard !mapped.isEmpty else { return nil }

        let hay = String(mapped.map(\.ch))
        var matchRange: Range<Int>?

        // Tier 1: Exact substring match.
        if let r = hay.range(of: needle) {
            let start = hay.distance(from: hay.startIndex, to: r.lowerBound)
            let len = hay.distance(from: r.lowerBound, to: r.upperBound)
            matchRange = start..<(start + len)
        }
        // Tier 2: Case-insensitive substring match.
        if matchRange == nil, let r = hay.range(of: needle, options: [.caseInsensitive]) {
            let start = hay.distance(from: hay.startIndex, to: r.lowerBound)
            let len = hay.distance(from: r.lowerBound, to: r.upperBound)
            matchRange = start..<(start + len)
        }
        // Tier 3: Canonical whitespace/punctuation-tolerant match (handles OCR quote/dash/comma drift).
        if matchRange == nil {
            let canonNeedle = String(needle.compactMap(canonicalChar))
            if canonNeedle.count >= 3 {
                var canonChars: [(ch: Character, origIdx: Int)] = []
                canonChars.reserveCapacity(mapped.count)
                for (i, item) in mapped.enumerated() {
                    if let cc = canonicalChar(item.ch) {
                        canonChars.append((cc, i))
                    }
                }
                let canonHay = String(canonChars.map(\.ch))
                if let r = canonHay.range(of: canonNeedle) {
                    let cs = canonHay.distance(from: canonHay.startIndex, to: r.lowerBound)
                    let cl = canonHay.distance(from: r.lowerBound, to: r.upperBound)
                    if cs + cl - 1 < canonChars.count {
                        let origStart = canonChars[cs].origIdx
                        let origEnd = canonChars[cs + cl - 1].origIdx
                        matchRange = origStart..<(origEnd + 1)
                    }
                }
            }
        }

        guard let range = matchRange, !range.isEmpty else { return nil }

        // Union matched character rectangles per line.
        var byLine: [Int: CanvasCSSRect] = [:]
        for idx in range {
            let item = mapped[idx]
            guard let charIdx = item.charIndex,
                  let line = paragraph.lines[safe: item.lineIndex],
                  let rect = line.charRects[safe: charIdx],
                  rect.isValid else {
                continue
            }
            if let existing = byLine[item.lineIndex] {
                byLine[item.lineIndex] = existing.union(rect)
            } else {
                byLine[item.lineIndex] = rect
            }
        }

        let rects = byLine.keys.sorted().compactMap { lineIdx -> CanvasCSSRect? in
            guard let rect = byLine[lineIdx], rect.isValid else { return nil }
            return rect.expandedVertically(by: 1.5, maxHeight: paragraph.canvasHeight)
        }
        return rects.isEmpty ? nil : rects
    }

    /// Deduplicates boundary lines that repeat across overlapping vertical-scroll captures.
    public static func deduplicateSequentialExcerpts(_ excerpts: [String], maxTotalChars: Int = 32_000) -> (text: String, truncated: Bool) {
        var accumulatedLines: [String] = []
        var totalChars = 0
        var truncated = false

        func normLine(_ line: String) -> String {
            String(line.compactMap(canonicalChar))
        }

        for raw in excerpts {
            let incoming = raw
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !incoming.isEmpty else { continue }

            var startIdx = 0
            if !accumulatedLines.isEmpty {
                let tailCount = min(6, accumulatedLines.count)
                let tailNorms = accumulatedLines.suffix(tailCount).map(normLine)
                let maxOverlap = min(tailCount, incoming.count)
                for overlap in stride(from: maxOverlap, through: 1, by: -1) {
                    let headNorms = incoming.prefix(overlap).map(normLine)
                    if Array(tailNorms.suffix(overlap)) == headNorms {
                        startIdx = overlap
                        break
                    }
                }
            }

            for line in incoming.dropFirst(startIdx) {
                let sep = accumulatedLines.isEmpty ? 0 : 1
                if totalChars + sep + line.count > maxTotalChars {
                    let remaining = maxTotalChars - totalChars - sep
                    if remaining >= 20 {
                        accumulatedLines.append(String(line.prefix(remaining)))
                        totalChars += sep + remaining
                    }
                    truncated = true
                    return (accumulatedLines.joined(separator: "\n"), true)
                }
                accumulatedLines.append(line)
                totalChars += sep + line.count
            }
        }
        return (accumulatedLines.joined(separator: "\n"), truncated)
    }

    // MARK: - Internal Helpers

    private static func orderSurfacesForReading(_ surfaces: [CanvasOCRSurfaceLines]) -> [CanvasOCRSurfaceLines] {
        guard surfaces.count > 1 else { return surfaces }
        return surfaces.sorted { lhs, rhs in
            let vOverlap = min(lhs.viewportRect.bottom, rhs.viewportRect.bottom) - max(lhs.viewportRect.top, rhs.viewportRect.top)
            let minH = min(lhs.viewportRect.height, rhs.viewportRect.height)
            if minH > 0 && vOverlap > minH * 0.45 {
                if abs(lhs.viewportRect.left - rhs.viewportRect.left) > 10 {
                    return lhs.viewportRect.left < rhs.viewportRect.left
                }
            }
            if abs(lhs.viewportRect.top - rhs.viewportRect.top) > 10 {
                return lhs.viewportRect.top < rhs.viewportRect.top
            }
            return lhs.index < rhs.index
        }
    }

    private static func normalizeLines(_ inputs: [CanvasOCRLineInput], clip: CanvasCSSRect) -> [CanvasOCRLine] {
        var out: [CanvasOCRLine] = []
        for input in inputs {
            let trimmed = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, input.rect.isValid else { continue }
            // Drop standalone tiny page-number footers at the very bottom margin.
            if isBottomMarginPageCounter(trimmed, rect: input.rect, clip: clip) {
                continue
            }
            let rects = ensuredCharRects(for: trimmed, original: input.text, lineRect: input.rect, rawCharRects: input.charRects)
            out.append(CanvasOCRLine(text: trimmed, rect: input.rect, charRects: rects))
        }
        return out
    }

    private static func isBottomMarginPageCounter(_ text: String, rect: CanvasCSSRect, clip: CanvasCSSRect) -> Bool {
        guard clip.height > 100 else { return false }
        let relativeTop = (rect.top - clip.top) / clip.height
        guard relativeTop > 0.935 && text.count <= 12 else { return false }
        return text.range(of: #"^(?:\d+(?:\s*/\s*\d+|%)?|第\s*\d+\s*页)$"#, options: .regularExpression) != nil
    }

    private static func ensuredCharRects(
        for trimmed: String,
        original: String,
        lineRect: CanvasCSSRect,
        rawCharRects: [CanvasCSSRect]
    ) -> [CanvasCSSRect] {
        let count = trimmed.count
        guard count > 0 else { return [] }
        if rawCharRects.count == count && rawCharRects.allSatisfy(\.isValid) {
            return rawCharRects
        }
        if rawCharRects.count == original.count {
            let origChars = Array(original)
            var start = 0
            while start < origChars.count && origChars[start].isWhitespace { start += 1 }
            var end = origChars.count
            while end > start && origChars[end - 1].isWhitespace { end -= 1 }
            if end - start == count {
                let sliced = Array(rawCharRects[start..<end])
                if sliced.allSatisfy(\.isValid) {
                    return sliced
                }
            }
        }
        // Proportional fallback across lineRect width.
        let step = lineRect.width / Double(count)
        return (0..<count).map { i in
            CanvasCSSRect(
                left: lineRect.left + Double(i) * step,
                top: lineRect.top,
                width: max(1.0, step),
                height: lineRect.height
            )
        }
    }

    private static func splitIntoColumnsIfNeeded(_ lines: [CanvasOCRLine], clip: CanvasCSSRect) -> [[CanvasOCRLine]] {
        guard lines.count >= 8, clip.width >= 600 else { return [lines] }
        let centerX = clip.left + clip.width * 0.5
        let gutterHalf = clip.width * 0.025
        var leftCol: [CanvasOCRLine] = []
        var rightCol: [CanvasOCRLine] = []
        var crossing = 0

        for line in lines {
            if line.rect.right <= centerX + gutterHalf {
                leftCol.append(line)
            } else if line.rect.left >= centerX - gutterHalf {
                rightCol.append(line)
            } else {
                crossing += 1
            }
        }
        let total = lines.count
        if leftCol.count >= 4 && rightCol.count >= 4 && Double(crossing) / Double(total) <= 0.12 {
            // Assign any rare crossing title/header to top of left column in vertical order.
            if crossing > 0 {
                let crossLines = lines.filter { $0.rect.right > centerX + gutterHalf && $0.rect.left < centerX - gutterHalf }
                return [crossLines + leftCol, rightCol]
            }
            return [leftCol, rightCol]
        }
        return [lines]
    }

    private static func mergeSameRowLines(_ lines: [CanvasOCRLine]) -> [CanvasOCRLine] {
        let sorted = lines.sorted { lhs, rhs in
            if abs(lhs.rect.midY - rhs.rect.midY) <= min(lhs.rect.height, rhs.rect.height) * 0.45 {
                return lhs.rect.left < rhs.rect.left
            }
            return lhs.rect.top < rhs.rect.top
        }
        var rows: [[CanvasOCRLine]] = []
        for line in sorted {
            if var lastRow = rows.last, let anchor = lastRow.first {
                let vOverlap = min(anchor.rect.bottom, line.rect.bottom) - max(anchor.rect.top, line.rect.top)
                let minH = min(anchor.rect.height, line.rect.height)
                if minH > 0 && vOverlap > minH * 0.5 {
                    lastRow.append(line)
                    rows[rows.count - 1] = lastRow
                    continue
                }
            }
            rows.append([line])
        }

        var merged: [CanvasOCRLine] = []
        for row in rows {
            let ordered = row.sorted { $0.rect.left < $1.rect.left }
            guard var current = ordered.first else { continue }
            for next in ordered.dropFirst() {
                let gap = next.rect.left - current.rect.right
                let maxGap = max(min(current.rect.height, next.rect.height) * 4.0, 56.0)
                if gap <= maxGap {
                    let addSpace = gap > min(current.rect.height, next.rect.height) * 0.25
                        || needsJoinSpace(between: current.text, and: next.text)
                    var combinedText = current.text
                    var combinedCharRects = current.charRects
                    if addSpace {
                        combinedText.append(" ")
                        let spaceRect = CanvasCSSRect(
                            left: current.rect.right,
                            top: min(current.rect.top, next.rect.top),
                            width: max(1.0, gap),
                            height: max(current.rect.height, next.rect.height)
                        )
                        combinedCharRects.append(spaceRect)
                    }
                    combinedText.append(next.text)
                    combinedCharRects.append(contentsOf: next.charRects)
                    current = CanvasOCRLine(
                        text: combinedText,
                        rect: current.rect.union(next.rect),
                        charRects: combinedCharRects
                    )
                } else {
                    merged.append(current)
                    current = next
                }
            }
            merged.append(current)
        }
        return merged.sorted { $0.rect.top < $1.rect.top }
    }

    private static func clusterLinesIntoParagraphs(_ lines: [CanvasOCRLine]) -> [[CanvasOCRLine]] {
        guard !lines.isEmpty else { return [] }
        let medH = medianLineHeight(lines)
        var gaps: [Double] = []
        for i in 1..<lines.count {
            let g = lines[i].rect.top - lines[i - 1].rect.bottom
            if g >= -medH * 0.25 && g <= medH * 3.0 {
                gaps.append(max(0, g))
            }
        }
        let medGap = median(gaps) ?? (medH * 0.35)
        let lefts = lines.map(\.rect.left).sorted()
        let rights = lines.map(\.rect.right).sorted()
        let colLeft = percentile(lefts, p: 0.15) ?? lines[0].rect.left
        let colRight = percentile(rights, p: 0.85) ?? lines[0].rect.right

        var groups: [[CanvasOCRLine]] = [[lines[0]]]
        for i in 1..<lines.count {
            let prev = lines[i - 1]
            let curr = lines[i]
            let gap = curr.rect.top - prev.rect.bottom
            let largeGap = gap > max(medGap * 1.65, medH * 0.65)
            let heightJump = abs(curr.rect.height - prev.rect.height) > medH * 0.35
            let isIndented = (curr.rect.left - colLeft) > medH * 1.15
                && (prev.rect.left - colLeft) < medH * 1.0
            let prevShortEnd = (colRight - prev.rect.right) > medH * 2.1
                && endsWithTerminalPunctuation(prev.text)

            if largeGap || heightJump || isIndented || prevShortEnd {
                groups.append([curr])
            } else {
                groups[groups.count - 1].append(curr)
            }
        }
        return groups
    }

    private static func joinParagraphTextAndClassify(_ lines: [CanvasOCRLine], referenceHeight: Double) -> (String, String) {
        var acc = ""
        for (idx, line) in lines.enumerated() {
            if idx > 0, let prev = lines[safe: idx - 1], needsJoinSpace(between: prev.text, and: line.text) {
                acc.append(" ")
            }
            acc.append(line.text)
        }
        let avgH = lines.map(\.rect.height).reduce(0, +) / Double(max(1, lines.count))
        let isChapterPattern = acc.range(
            of: #"^(?:第[0-9一二三四五六七八九十百千零〇]+[章节回部篇]|Chapter\s+\d+|\d+(?:\.\d+)?\s+\S)"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
        let isHeading = lines.count <= 2 && acc.count <= 64 && (avgH >= referenceHeight * 1.22 || isChapterPattern)
        return (acc, isHeading ? "heading" : "paragraph")
    }

    static func needsJoinSpace(between prev: String, and next: String) -> Bool {
        guard let last = prev.last, let first = next.first else { return false }
        if last.isWhitespace || first.isWhitespace { return false }
        return isLatinOrDigit(last) && isLatinOrDigit(first)
    }

    private static func isLatinOrDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = scalar.value
        return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    private static func endsWithTerminalPunctuation(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return "。！？…”』」）.!?:".contains(last)
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func canonicalChar(_ ch: Character) -> Character? {
        if ch.isWhitespace { return nil }
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if v == 0x200B || v == 0x200C || v == 0x200D || v == 0xFEFF || v == 0x00AD {
                return nil
            }
        }
        switch ch {
        case "“", "”", "「", "」", "『", "』", "\"": return "\""
        case "‘", "’", "'": return "'"
        case "–", "—", "―", "-": return "-"
        case "，", ",": return ","
        case "。", ".": return "."
        case "：", ":": return ":"
        case "；", ";": return ";"
        case "！", "!": return "!"
        case "？", "?": return "?"
        case "（", "(": return "("
        case "）", ")": return ")"
        default:
            return Character(String(ch).lowercased())
        }
    }

    private static func medianLineHeight(_ lines: [CanvasOCRLine]) -> Double {
        median(lines.map(\.rect.height)) ?? 20.0
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 0 ? (s[mid - 1] + s[mid]) * 0.5 : s[mid]
    }

    private static func percentile(_ sorted: [Double], p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return sorted[idx]
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// Bounded, purely in-memory reading buffer accumulating screens already read in the current book/chapter.
public struct BufferedCanvasScreen: Equatable, Sendable {
    public let fingerprint: String
    public let bookTitle: String
    public let chapterTitle: String
    public let pageInfo: String
    public let excerpt: String
    public let capturedAt: Date

    public init(
        fingerprint: String,
        bookTitle: String,
        chapterTitle: String,
        pageInfo: String = "",
        excerpt: String,
        capturedAt: Date = Date()
    ) {
        self.fingerprint = fingerprint
        self.bookTitle = String(bookTitle.prefix(160))
        self.chapterTitle = String(chapterTitle.prefix(200))
        self.pageInfo = String(pageInfo.prefix(80))
        self.excerpt = String(excerpt.prefix(4_000))
        self.capturedAt = capturedAt
    }
}

public struct WeReadChapterBuffer: Sendable {
    public static let maxScreensPerBook = 24
    public static let maxTrackedBooks = 8
    private static let minScreenChars = 20

    public struct ChapterScanMeta: Equatable, Sendable {
        public let chapterKey: String
        public let chapterIndex: Int
        public let chapterTitle: String
        public let bookTitle: String
        public let isCompleteChapter: Bool
        public let truncated: Bool
        public let scannedScreenCount: Int
        public let catalog: [String]
        public let scannedAt: Date

        public init(
            chapterKey: String,
            chapterIndex: Int,
            chapterTitle: String,
            bookTitle: String,
            isCompleteChapter: Bool,
            truncated: Bool,
            scannedScreenCount: Int,
            catalog: [String],
            scannedAt: Date = Date()
        ) {
            self.chapterKey = chapterKey
            self.chapterIndex = chapterIndex
            self.chapterTitle = chapterTitle
            self.bookTitle = bookTitle
            self.isCompleteChapter = isCompleteChapter
            self.truncated = truncated
            self.scannedScreenCount = scannedScreenCount
            self.catalog = catalog
            self.scannedAt = scannedAt
        }
    }

    private var screensByKey: [String: [BufferedCanvasScreen]] = [:]
    private var chapterScansByKey: [String: ChapterScanMeta] = [:]
    private var keyOrder: [String] = []

    public init() {}

    public static func bookKey(scopeID: String, url rawURL: String) -> String? {
        guard let url = SafariBrowserPolicy.publicWebURL(rawURL),
              let host = url.host?.lowercased(),
              host == "weread.qq.com" || host.hasSuffix(".weread.qq.com") else {
            return nil
        }
        let path = url.path.isEmpty ? "/" : url.path
        return "\(scopeID)\n\(host)\(path)"
    }

    public static func chapterKey(chapterIndex: Int, chapterTitle: String) -> String {
        if chapterIndex >= 0 {
            return "idx:\(chapterIndex)"
        }
        let clean = chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "current" : "title:\(clean.prefix(120))"
    }

    @discardableResult
    public mutating func record(scopeID: String, url: String, screen: BufferedCanvasScreen) -> Int {
        guard let key = Self.bookKey(scopeID: scopeID, url: url) else { return 0 }
        let cleaned = screen.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= Self.minScreenChars, !screen.fingerprint.isEmpty else {
            return screensByKey[key]?.count ?? 0
        }

        var list = screensByKey[key] ?? []
        if let existingIdx = list.firstIndex(where: { $0.fingerprint == screen.fingerprint }) {
            list[existingIdx] = screen
        } else if let last = list.last, Self.hasHighOverlap(last.excerpt, cleaned) {
            list[list.count - 1] = screen
        } else {
            list.append(screen)
            if list.count > Self.maxScreensPerBook {
                list.removeFirst(list.count - Self.maxScreensPerBook)
            }
        }
        screensByKey[key] = list
        touchKey(key)
        return list.count
    }

    @discardableResult
    public mutating func storeChapterScan(
        scopeID: String,
        url: String,
        chapterIndex: Int,
        chapterTitle: String,
        bookTitle: String,
        catalog: [String],
        orderedScreens: [BufferedCanvasScreen],
        isCompleteChapter: Bool,
        truncated: Bool,
        now: Date = Date()
    ) -> Int {
        guard let key = Self.bookKey(scopeID: scopeID, url: url) else { return 0 }
        var deduped: [BufferedCanvasScreen] = []
        var seenFP: Set<String> = []
        for screen in orderedScreens {
            let trimmed = screen.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= Self.minScreenChars, !screen.fingerprint.isEmpty else { continue }
            guard seenFP.insert(screen.fingerprint).inserted else { continue }
            if let last = deduped.last, Self.hasHighOverlap(last.excerpt, trimmed) {
                continue
            }
            deduped.append(screen)
            if deduped.count >= Self.maxScreensPerBook { break }
        }
        guard !deduped.isEmpty else { return screensByKey[key]?.count ?? 0 }
        screensByKey[key] = deduped
        let cKey = Self.chapterKey(chapterIndex: chapterIndex, chapterTitle: chapterTitle)
        chapterScansByKey[key] = ChapterScanMeta(
            chapterKey: cKey,
            chapterIndex: chapterIndex,
            chapterTitle: chapterTitle,
            bookTitle: bookTitle,
            isCompleteChapter: isCompleteChapter,
            truncated: truncated,
            scannedScreenCount: deduped.count,
            catalog: Array(catalog.prefix(80)),
            scannedAt: now
        )
        touchKey(key)
        return deduped.count
    }

    public func chapterScanMeta(scopeID: String, url: String, chapterIndex: Int, chapterTitle: String) -> ChapterScanMeta? {
        guard let key = Self.bookKey(scopeID: scopeID, url: url),
              let meta = chapterScansByKey[key] else {
            return nil
        }
        let expected = Self.chapterKey(chapterIndex: chapterIndex, chapterTitle: chapterTitle)
        return meta.chapterKey == expected ? meta : nil
    }

    public func latestChapterScanMeta(scopeID: String, url: String) -> ChapterScanMeta? {
        guard let key = Self.bookKey(scopeID: scopeID, url: url) else { return nil }
        return chapterScansByKey[key]
    }

    public func fullChapterText(scopeID: String, url: String, maxChars: Int = 32_000) -> (text: String, screenCount: Int, truncated: Bool)? {
        guard let key = Self.bookKey(scopeID: scopeID, url: url),
              let list = screensByKey[key], !list.isEmpty else {
            return nil
        }
        let merged = CanvasOCRLayout.deduplicateSequentialExcerpts(list.map(\.excerpt), maxTotalChars: maxChars)
        guard !merged.text.isEmpty else { return nil }
        return (merged.text, list.count, merged.truncated)
    }

    public func screenCount(scopeID: String, url: String) -> Int {
        guard let key = Self.bookKey(scopeID: scopeID, url: url) else { return 0 }
        return screensByKey[key]?.count ?? 0
    }

    public func previousScreens(
        scopeID: String,
        url: String,
        excludingFingerprint: String,
        maxTotalChars: Int = 6_000
    ) -> [BufferedCanvasScreen] {
        guard let key = Self.bookKey(scopeID: scopeID, url: url),
              let list = screensByKey[key], !list.isEmpty else {
            return []
        }
        let filtered = list.filter { $0.fingerprint != excludingFingerprint }
        guard !filtered.isEmpty else { return [] }
        // Keep the most recent prior screens within character budget, returned in chronological order.
        var selected: [BufferedCanvasScreen] = []
        var budget = max(0, maxTotalChars)
        for item in filtered.reversed() {
            if budget <= 0 { break }
            let slice = String(item.excerpt.prefix(budget))
            guard !slice.isEmpty else { break }
            budget -= slice.count
            selected.append(BufferedCanvasScreen(
                fingerprint: item.fingerprint,
                bookTitle: item.bookTitle,
                chapterTitle: item.chapterTitle,
                pageInfo: item.pageInfo,
                excerpt: slice,
                capturedAt: item.capturedAt
            ))
        }
        return selected.reversed()
    }

    public mutating func clear(scopeID: String) {
        let prefix = scopeID + "\n"
        keyOrder.removeAll { $0.hasPrefix(prefix) }
        screensByKey = screensByKey.filter { !$0.key.hasPrefix(prefix) }
        chapterScansByKey = chapterScansByKey.filter { !$0.key.hasPrefix(prefix) }
    }

    public mutating func clearAll() {
        screensByKey.removeAll()
        chapterScansByKey.removeAll()
        keyOrder.removeAll()
    }

    private mutating func touchKey(_ key: String) {
        keyOrder.removeAll { $0 == key }
        keyOrder.append(key)
        while keyOrder.count > Self.maxTrackedBooks {
            let evicted = keyOrder.removeFirst()
            screensByKey.removeValue(forKey: evicted)
            chapterScansByKey.removeValue(forKey: evicted)
        }
    }

    private static func hasHighOverlap(_ a: String, _ b: String) -> Bool {
        let lhs = Set(a.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).flatMap { chunk -> [String] in
            let s = String(chunk)
            if s.count <= 4 { return [s] }
            let chars = Array(s)
            return (0...(chars.count - 4)).map { String(chars[$0..<($0 + 4)]) }
        })
        let rhs = Set(b.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).flatMap { chunk -> [String] in
            let s = String(chunk)
            if s.count <= 4 { return [s] }
            let chars = Array(s)
            return (0...(chars.count - 4)).map { String(chars[$0..<($0 + 4)]) }
        })
        let denom = min(lhs.count, rhs.count)
        guard denom >= 8 else { return a == b }
        let shared = lhs.intersection(rhs).count
        return Double(shared) / Double(denom) >= 0.85
    }
}
