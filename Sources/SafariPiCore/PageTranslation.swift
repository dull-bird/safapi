import Foundation

public enum PageTranslationMode: String, Codable, CaseIterable, Sendable {
    case off
    case bilingual
    case replace
}

public enum PageTranslationTargetLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case zhHans = "zh-Hans"
    case en = "en"
    case ja = "ja"

    public var id: String { rawValue }

    public var promptLanguageName: String {
        switch self {
        case .auto, .zhHans:
            return "Simplified Chinese (简体中文)"
        case .en:
            return "English"
        case .ja:
            return "Japanese (日本語)"
        }
    }

    public func menuLabel(for appLang: ResolvedAppLanguage) -> String {
        switch self {
        case .auto:
            return appLang == .en ? "Auto (ZH <-> EN)" : "自动检测 (中英互译)"
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        case .ja:
            return "日本語"
        }
    }

    /// Resolves `.auto` from sample page text: predominantly CJK ideographs -> English; otherwise -> Simplified Chinese.
    public func resolve(sampleText: String) -> PageTranslationTargetLanguage {
        guard self == .auto else { return self }
        let counts = ScriptCounts(sampleText)
        if counts.cjkIdeographs > 0 && counts.cjkIdeographs * 2 >= max(counts.latinLetters, 1) {
            return .en
        }
        return .zhHans
    }
}

public struct PageTranslationBlock: Equatable, Codable, Sendable {
    public let elementId: String
    public let kind: String
    public let text: String
    public let inViewport: Bool
    public let nearViewport: Bool
    public let top: Double

    public init(
        elementId: String,
        kind: String = "paragraph",
        text: String,
        inViewport: Bool = false,
        nearViewport: Bool = false,
        top: Double = 0
    ) {
        self.elementId = elementId
        self.kind = kind
        self.text = text
        self.inViewport = inViewport
        self.nearViewport = nearViewport
        self.top = top
    }
}

public struct PageTranslationBatch: Equatable, Sendable {
    public let items: [PageTranslationBlock]
}

public enum PageTranslationPlanner {
    public static func isAlreadyPredominantlyInTargetLanguage(_ text: String, target: PageTranslationTargetLanguage) -> Bool {
        let resolvedTarget = target == .auto ? .zhHans : target
        let counts = ScriptCounts(text)
        let meaningful = counts.cjkIdeographs + counts.kana + counts.latinLetters
        guard meaningful >= 4 else { return false }
        switch resolvedTarget {
        case .auto, .zhHans:
            return Double(counts.cjkIdeographs) / Double(meaningful) >= 0.55 && counts.kana == 0
        case .en:
            return Double(counts.latinLetters) / Double(meaningful) >= 0.85 && counts.cjkIdeographs == 0 && counts.kana == 0
        case .ja:
            return counts.kana > 0 && Double(counts.cjkIdeographs + counts.kana) / Double(meaningful) >= 0.6
        }
    }

    public static func isSkippable(_ text: String, target: PageTranslationTargetLanguage) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return true }
        let counts = ScriptCounts(trimmed)
        if counts.cjkIdeographs + counts.kana + counts.latinLetters < 2 {
            return true
        }
        if isAlreadyPredominantlyInTargetLanguage(trimmed, target: target) {
            return true
        }
        return false
    }

    public static func planBatches(
        blocks: [PageTranslationBlock],
        target: PageTranslationTargetLanguage,
        maxBlocksPerBatch: Int = 10,
        maxCharsPerBatch: Int = 2600,
        maxTotalBlocks: Int = 120,
        firstBatchMaxBlocks: Int? = nil,
        firstBatchMaxChars: Int? = nil
    ) -> [PageTranslationBatch] {
        let effectiveTarget = target == .auto ? .zhHans : target
        let filtered = blocks.filter { !isSkippable($0.text, target: effectiveTarget) }
        guard !filtered.isEmpty else { return [] }

        let prioritized = filtered.sorted { lhs, rhs in
            if lhs.inViewport != rhs.inViewport {
                return lhs.inViewport && !rhs.inViewport
            }
            if lhs.nearViewport != rhs.nearViewport {
                return lhs.nearViewport && !rhs.nearViewport
            }
            let lhsBelowOrVisible = lhs.top >= -40
            let rhsBelowOrVisible = rhs.top >= -40
            if lhsBelowOrVisible != rhsBelowOrVisible {
                return lhsBelowOrVisible && !rhsBelowOrVisible
            }
            return lhs.top < rhs.top
        }

        let capped = Array(prioritized.prefix(max(1, maxTotalBlocks)))
        var batches: [PageTranslationBatch] = []
        var current: [PageTranslationBlock] = []
        var currentChars = 0

        for block in capped {
            let capBlocks = max(1, batches.isEmpty ? (firstBatchMaxBlocks ?? maxBlocksPerBatch) : maxBlocksPerBatch)
            let capChars = max(1, batches.isEmpty ? (firstBatchMaxChars ?? maxCharsPerBatch) : maxCharsPerBatch)
            let blockLen = min(block.text.count, capChars)
            if !current.isEmpty && (current.count >= capBlocks || currentChars + blockLen > capChars) {
                batches.append(PageTranslationBatch(items: current))
                current = []
                currentChars = 0
            }
            current.append(block)
            currentChars += blockLen
        }
        if !current.isEmpty {
            batches.append(PageTranslationBatch(items: current))
        }
        return batches
    }

    public static func planViewportBatches(
        blocks: [PageTranslationBlock],
        target: PageTranslationTargetLanguage,
        firstBatchMaxBlocks: Int = 4,
        firstBatchMaxChars: Int = 1000,
        maxBlocksPerBatch: Int = 8,
        maxCharsPerBatch: Int = 2000,
        maxTotalBlocks: Int = 36
    ) -> [PageTranslationBatch] {
        let effectiveTarget = target == .auto ? .zhHans : target
        let relevant = blocks.filter { !isSkippable($0.text, target: effectiveTarget) }
        guard !relevant.isEmpty else { return [] }
        let scoped = relevant.filter { $0.inViewport || $0.nearViewport }
        let selected = scoped.isEmpty
            ? Array(relevant.sorted { abs($0.top) < abs($1.top) }.prefix(20))
            : scoped
        return planBatches(
            blocks: selected,
            target: target,
            maxBlocksPerBatch: maxBlocksPerBatch,
            maxCharsPerBatch: maxCharsPerBatch,
            maxTotalBlocks: maxTotalBlocks,
            firstBatchMaxBlocks: firstBatchMaxBlocks,
            firstBatchMaxChars: firstBatchMaxChars
        )
    }
}

public enum PageTranslationModelSelector {
    public static func selectFastestModel(from models: [(id: String, name: String)]) -> (id: String, name: String)? {
        let deprecated = #/\b(?:deprecated|legacy|retired)\b/#.ignoresCase()
        let active = models.filter { item in
            let combined = "\(item.id) \(item.name)"
            return !item.id.isEmpty && combined.firstMatch(of: deprecated) == nil
        }
        let pool = active.isEmpty ? models.filter { !$0.id.isEmpty } : active
        guard !pool.isEmpty else { return nil }

        let tier1 = #/flash[-_ ]?lite|\blite\b|\bnano\b/#.ignoresCase()
        let tier2 = #/\bmini\b|\bhaiku\b|\bturbo\b|\bfast\b|\bsmall\b/#.ignoresCase()
        let tier3 = #/\bflash\b|\bsonnet\b|\bair\b|\bquick\b/#.ignoresCase()

        for pattern in [tier1, tier2, tier3] {
            if let match = pool.first(where: { "\($0.id) \($0.name)".firstMatch(of: pattern) != nil }) {
                return match
            }
        }
        return pool.first
    }
}

private struct ScriptCounts {
    var cjkIdeographs = 0
    var kana = 0
    var latinLetters = 0

    init(_ text: String) {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0xF900...0xFAFF).contains(v) {
                cjkIdeographs += 1
            } else if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
                kana += 1
            } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) || (0x00C0...0x024F).contains(v) {
                latinLetters += 1
            }
        }
    }
}
