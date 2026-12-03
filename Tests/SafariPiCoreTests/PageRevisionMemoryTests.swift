import Foundation
import Testing
@testable import SafariPiCore

struct PageRevisionMemoryTests {
    @Test func preservesBothSidesWithoutRepeatingStableVersions() {
        var memory = PageRevisionMemory()
        let url = "https://example.org/article"
        #expect(memory.record(url: url, blocks: ["Intro", "old claim"]) == nil)
        #expect(memory.record(url: url, blocks: ["Intro", "old claim"]) == nil)
        let change = memory.record(url: url, blocks: ["Intro", "new evidence"])
        #expect(change?.previous == "old claim")
        #expect(change?.current == "new evidence")
        #expect(memory.notes.count == 1)
        for n in 1...8 { memory.record(url: url, blocks: ["Update \(n)"]) }
        #expect(memory.notes.count == 3)
        #expect(memory.notes.last?.current == "Update 8")
        memory.clear()
        #expect(memory.notes.isEmpty)
    }
    @Test func limitsNotesAndRejectsSensitivePages() {
        var memory = PageRevisionMemory()
        #expect(memory.record(url: "https://mail.google.com/inbox", blocks: ["private"]) == nil)
        for page in 1...40 {
            let url = "https://example.org/\(page)"
            memory.record(url: url, blocks: [String(repeating: "a", count: 20_000)])
            memory.record(url: url, blocks: [String(repeating: "b", count: 20_000)])
        }
        #expect(memory.notes.count == 24)
        #expect(memory.notes.allSatisfy { $0.previous.count <= 2000 && $0.current.count <= 2000 })
    }
}
