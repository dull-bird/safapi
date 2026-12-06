import Combine
import Foundation
import SafariPiCore

/// Completed turns retain their DTO and revision; streaming rebuilds only changed turns.
@MainActor final class TranscriptPresentationCache: ObservableObject {
    private struct Cached {
        let original: ChatEntry
        let diagnostics: Bool
        let collapsed: Bool
        let textLimit: Int
        let value: ChatTranscriptPayload.Entry
    }
    private var values: [String: Cached] = [:]
    private var revision = 0
    func nextRevision(for candidate: ChatTranscriptPayload.Entry) -> Int {
        if let cached = values[candidate.id]?.value {
            var comparison = cached; comparison.revision = candidate.revision
            if comparison == candidate { return cached.revision }
        }
        revision += 1; return revision
    }
    func lookup(_ entry: ChatEntry, diagnostics: Bool, collapsed: Bool, textLimit: Int) -> ChatTranscriptPayload.Entry? {
        guard let value = values[entry.id], value.diagnostics == diagnostics, value.collapsed == collapsed, value.textLimit == textLimit,
              value.original == entry else { return nil }
        return value.value
    }
    func store(_ value: ChatTranscriptPayload.Entry, original: ChatEntry, diagnostics: Bool, collapsed: Bool, textLimit: Int) {
        values[original.id] = Cached(original: original, diagnostics: diagnostics, collapsed: collapsed, textLimit: textLimit, value: value)
    }
    func retain(_ ids: Set<String>) { values = values.filter { ids.contains($0.key) } }
}

/// Aggregate presentation limits apply before JSON encoding, including diagnostic/attachment text.
struct TranscriptTextBudget {
    static let maximumBytes = 2_000_000
    static let maximumEntries = 2_000
    var remaining: Int
    var truncated = false
    static func prefix(_ value: String, bytes: Int) -> String {
        let utf8 = value.utf8
        var end = utf8.index(utf8.startIndex, offsetBy: max(0, bytes), limitedBy: utf8.endIndex) ?? utf8.endIndex
        while end != utf8.startIndex && end != utf8.endIndex && utf8[end] & 0xC0 == 0x80 { end = utf8.index(before: end) }
        return String(decoding: utf8[..<end], as: UTF8.self)
    }
    mutating func take(_ value: String, limit: Int = .max) -> String {
        let result = Self.prefix(value, bytes: min(remaining, limit))
        remaining -= result.utf8.count
        if result.utf8.count < value.utf8.count { truncated = true }
        return result
    }
    mutating func plainText(_ entry: ChatEntry) -> String {
        var result = "", hasTextBlock = false
        for block in entry.blocks {
            guard case .text(let value, _) = block.kind else { continue }
            if hasTextBlock { result += take("\n\n") }
            hasTextBlock = true; result += take(value)
            // No need to join or copy the rest of a large original.
            if remaining == 0 { truncated = true; break }
        }
        return hasTextBlock ? result : take(entry.text)
    }
}

enum TranscriptCopyPolicy {
    static func text(original: ChatEntry?, supplied: String?) -> String? {
        if let original { return original.plainText } // Trusted native original is not the bounded preview.
        guard let supplied, supplied.utf8.count <= 800_000 else { return nil }
        return supplied
    }
}

/// A full snapshot only on scope/generation changes. Subsequent streaming packets contain
/// changed entries and, only when needed, a replacement ID order. Original history stays native.
struct ChatTranscriptUpdate: Encodable {
    let scopeKey: String
    let fontSize: Double
    let fontFamily: String
    let language: String
    let showProcessRecords: Bool
    let entries: [ChatTranscriptPayload.Entry]
    let emptyMessage: String?
    let emptyWarning: String?
    let liveActivity: String?
    let patch: Bool
    let order: [String]?
    init(_ next: ChatTranscriptPayload, previous: ChatTranscriptPayload?) {
        scopeKey = next.scopeKey; fontSize = next.fontSize; fontFamily = next.fontFamily
        language = next.language
        showProcessRecords = next.showProcessRecords
        emptyMessage = next.emptyMessage
        emptyWarning = next.emptyWarning
        liveActivity = next.liveActivity
        patch = previous?.scopeKey == next.scopeKey && previous?.language == next.language
        if patch, let previous {
            let old = Dictionary(previous.entries.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            entries = next.entries.filter { old[$0.id] != $0 }
            let ids = next.entries.map(\.id)
            order = ids == previous.entries.map(\.id) ? nil : ids
        } else { entries = next.entries; order = nil }
    }
}
