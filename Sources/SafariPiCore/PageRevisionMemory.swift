import Foundation

public struct PageRevisionNote: Codable, Equatable, Sendable {
    public let url: String
    public let capturedAt: Date
    public let scopeID: String?
    public let previous: String
    public let current: String
}
/// Bounded in-memory change notes. Persistent learning memory remains a separate choice.
public struct PageRevisionMemory: Sendable {
    public private(set) var notes: [PageRevisionNote] = []
    private var latest: [String: [String]] = [:]
    private var order: [String] = []
    public init() {}
    @discardableResult public mutating func record(url: String, blocks: [String], now: Date = Date(), scopeID: String? = nil) -> PageRevisionNote? {
        guard let canonical = CompanionPrivacy.canonicalURL(url) else { return nil }
        let key = (scopeID ?? "") + "\n" + canonical
        var budget = 100_000
        let bounded = Array(blocks.prefix(1200)).map { block in
            let text = String(block.prefix(min(6000, budget))); budget -= text.count; return text
        }
        let old = latest[key]
        latest[key] = bounded; order.removeAll { $0 == key }; order.append(key)
        while order.count > 3 { latest.removeValue(forKey: order.removeFirst()) }
        guard let old, old != bounded else { return nil }
        let previousSet = Set(old), currentSet = Set(bounded)
        let removed = old.filter { !currentSet.contains($0) }.joined(separator: "\n")
        let added = bounded.filter { !previousSet.contains($0) }.joined(separator: "\n")
        let note = PageRevisionNote(url: canonical, capturedAt: now, scopeID: scopeID, previous: String(removed.prefix(2000)), current: String(added.prefix(2000)))
        notes.append(note)
        while notes.filter({ $0.url == canonical && $0.scopeID == scopeID }).count > 3 { notes.remove(at: notes.firstIndex { $0.url == canonical && $0.scopeID == scopeID }!) }
        notes = Array(notes.suffix(24))
        return note
    }
    public mutating func clear() { notes = []; latest = [:]; order = [] }
}
