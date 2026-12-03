import Foundation
import Testing
@testable import SafariPiCore

struct CompanionMemoryTests {
    @Test func privacyRequiresExplicitExactSiteAndRejectsSensitiveURLs() {
        #expect(!CompanionPrivacy.allows("https://example.com/article", hosts: []))
        #expect(CompanionPrivacy.allows("https://example.com/article", hosts: ["example.com"]))
        #expect(!CompanionPrivacy.allows("https://evil.example.com/article", hosts: ["example.com"]))
        for raw in ["https://mail.google.com/mail/u/0", "https://example.com/login", "https://example.com/a?token=secret", "http://localhost", "file:///private/file"] {
            #expect(CompanionPrivacy.canonicalURL(raw) == nil)
        }
        #expect(CompanionPrivacy.canonicalURL("https://example.com/article?tracking=private#part") == "https://example.com/article")
        #expect(CompanionPrivacy.canonicalURL("https://www.youtube.com/watch?v=abc123") != CompanionPrivacy.canonicalURL("https://www.youtube.com/watch?v=def456"))
    }
    @Test func memoryPersistsBoundedEntriesAndSupportsRevocation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("memory.json")
        var store = CompanionMemoryStore(file: file)
        let now = Date()
        for n in 0..<160 { try store.record(url: "https://example.com/article", title: "Article", text: "\(n)" + String(repeating: "x", count: 3000), kind: "reading", now: now) }
        #expect(store.entries.count == 150)
        #expect(store.entries.allSatisfy { $0.text.count <= 2000 })
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        var restored = CompanionMemoryStore(file: file); try restored.load(now: now)
        #expect(restored.entries == store.entries)
        #expect(restored.related(to: "https://example.com/article", hosts: []).isEmpty)
        #expect(restored.related(to: "https://example.com/article", hosts: ["example.com"]).count == 3)
        #expect(restored.related(to: "https://example.com/article", hosts: ["example.com"], now: now.addingTimeInterval(31 * 86400)).isEmpty)
        try restored.forget(host: "example.com"); #expect(restored.entries.isEmpty)
        try restored.forget(); #expect(!FileManager.default.fileExists(atPath: file.path))
    }
    @Test func encodedMemoryBudgetAlsoBoundsEscapedText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var store = CompanionMemoryStore(file: root.appendingPathComponent("memory.json"))
        for n in 0..<100 { try store.record(url: "https://example.com/article", title: "title", text: "\(n)" + String(repeating: "\u{0000}", count: 2000), kind: "reading") }
        #expect(try Data(contentsOf: store.file).count <= 1_000_000)
        try store.load()
    }

    @Test func proactiveHintsAreDeduplicatedCooledAndBounded() {
        var gate = CompanionNudgeGate(); let now = Date()
        let first = gate.admit(key: "a", now: now); #expect(first)
        let duplicate = gate.admit(key: "a", now: now.addingTimeInterval(200)); #expect(!duplicate)
        let early = gate.admit(key: "b", now: now.addingTimeInterval(30)); #expect(!early)
        for n in 1...3 { let admitted = gate.admit(key: "\(n)", now: now.addingTimeInterval(Double(n * 200))); #expect(admitted) }
        let limited = gate.admit(key: "limit", now: now.addingTimeInterval(1000)); #expect(!limited)
        let later = gate.admit(key: "new-hour", now: now.addingTimeInterval(4000)); #expect(later)
    }
}
