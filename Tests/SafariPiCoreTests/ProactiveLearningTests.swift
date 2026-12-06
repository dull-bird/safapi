import Foundation
import Testing
@testable import SafariPiCore

private func verify(_ value: Bool) { #expect(value) }
struct ProactiveLearningTests {
    @Test func deduplicatesPerPageWithoutTimeHourlyOrDailyCaps() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var gate = ProactiveLearningGate()
        verify(gate.admit(key: "A/page", now: start))
        // Same page does not trigger twice
        verify(!gate.admit(key: "A/page", now: start.addingTimeInterval(180)))
        verify(gate.eligibility(key: "A/page", now: start.addingTimeInterval(180)) == .alreadyAttempted)
        // Different pages immediately admit back-to-back with no cooldown, hourly, or 24-hour cap
        for i in 1...25 {
            let key = "site/\(i)"
            #expect(gate.eligibility(key: key, now: start) == .available)
            verify(gate.admit(key: key, now: start))
        }
        // Historical timestamps from earlier sessions never block new pages
        var withPriorAttempts = ProactiveLearningGate(attempts: (0..<50).map { start.addingTimeInterval(-Double($0) * 60) })
        #expect(withPriorAttempts.eligibility(key: "fresh/page", now: start) == .available)
        verify(withPriorAttempts.admit(key: "fresh/page", now: start))
    }
    @Test func searchNavigationIdentityKeepsQueriesSeparateWithoutPersistingRawQueriesOrChangingMemoryIdentity() {
        let a = "https://www.google.com/search?q=wing+lift&utm_source=one"
        let b = "https://www.google.com/search?q=pressure+gradient"
        let keyA = ProactiveLearningGate.pageKey(scope: "A", url: a)
        #expect(keyA != ProactiveLearningGate.pageKey(scope: "A", url: b))
        #expect(keyA == ProactiveLearningGate.pageKey(scope: "A", url: a + "#result"))
        #expect(keyA == ProactiveLearningGate.pageKey(scope: "A", url: a.replacingOccurrences(of: "one", with: "two")))
        #expect(keyA != ProactiveLearningGate.pageKey(scope: "B", url: a))
        #expect(keyA?.contains("wing") == false && keyA?.contains("google") == false)
        #expect(CompanionPrivacy.canonicalURL(a) == CompanionPrivacy.canonicalURL(b))
        #expect(ProactiveLearningGate.pageKey(scope: "A", url: "https://example.org/login?password=secret") == nil)
    }
    @Test func admissionExposesAlreadyAttemptedOnlyForSamePage() {
        let now = Date(); var gate = ProactiveLearningGate()
        #expect(gate.eligibility(key: "one", now: now) == .available)
        verify(gate.admit(key: "one", now: now))
        #expect(gate.eligibility(key: "one", now: now.addingTimeInterval(180)) == .alreadyAttempted)
        #expect(gate.eligibility(key: "two", now: now) == .available)
    }
    @Test func profileIsExplicitPrivateEditableAndDeletable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LearningProfileStore(file: root.appendingPathComponent("profile.json"))
        #expect(try store.load() == LearningProfile())
        try store.save(.init(goals: "理解微积分", interests: "控制与运动"))
        #expect(try store.load().goals == "理解微积分")
        #expect((try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(throws: (any Error).self) { try store.save(.init(goals: String(repeating: "a", count: 2001))) }
        #expect(try store.load().goals == "理解微积分")
        try store.clear(); #expect(try store.load() == LearningProfile())
    }
    @Test func editingMemoryPreservesOriginTimeScopeAndIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var memory = CompanionMemoryStore(file: root.appendingPathComponent("memory.json"))
        let date = Date()
        try memory.record(url: "https://example.org/article", title: "Source", text: "old", kind: "discussion", now: date, scopeID: "topic-a")
        let old = try #require(memory.entries.first)
        try memory.update(id: old.id, text: "Corrected by the user")
        #expect(memory.entries[0].scopeID == "topic-a")
        #expect(memory.entries[0].capturedAt == date && memory.entries[0].id == old.id)
        var restored = CompanionMemoryStore(file: memory.file); try restored.load()
        #expect(restored.entries[0].text == "Corrected by the user")
        try restored.remove(id: old.id); #expect(restored.entries.isEmpty)
    }
    @Test func revisionsDoNotReclassifyAnotherTopicsOldContentAsCurrentEvidence() {
        var memory = PageRevisionMemory()
        memory.record(url: "https://example.org/article", blocks: ["Private prior claim"], scopeID: "A")
        verify(memory.record(url: "https://example.org/article", blocks: ["Other claim"], scopeID: "B") == nil)
        let change = memory.record(url: "https://example.org/article", blocks: ["Corrected other claim"], scopeID: "B")
        #expect(change?.scopeID == "B" && change?.previous == "Other claim")
    }
    @Test func discussionCannotBorrowAnOldOrOtherTopicsAnswer() {
        var transcript = PiChatTranscript()
        let time = Date()
        transcript.appendPreparedAssistant(text: "Old answer", model: "Synthetic", id: "old", timestamp: time.addingTimeInterval(-2))
        let candidate = DiscussionMemoryCandidate(url: "https://example.org/article", scope: "A", question: "Current question", startedAt: time)
        #expect(candidate.completedAnswer(in: transcript, currentScope: "A") == nil)
        transcript.appendPreparedAssistant(text: "Fresh answer", model: "Synthetic", id: "fresh", timestamp: time.addingTimeInterval(2))
        #expect(candidate.completedAnswer(in: transcript, currentScope: "B") == nil)
        #expect(candidate.completedAnswer(in: transcript, currentScope: "A") == nil)
        transcript.apply(.messageEnd(PiWireMessage(role: "assistant", text: "Actual manual answer", blocks: [.text("Actual manual answer")], stopReason: "stop")))
        #expect(candidate.completedAnswer(in: transcript, currentScope: "A") == "Actual manual answer")
    }
    @Test func preparedAssistantMessagesAreVisibleCodableAndDeduplicated() throws {
        var transcript = PiChatTranscript()
        transcript.appendPreparedAssistant(text: "A real introduction", model: "Selected", id: "intro")
        transcript.appendPreparedAssistant(text: "duplicate", model: "Selected", id: "intro")
        let restored = try JSONDecoder().decode(PiChatTranscript.self, from: JSONEncoder().encode(transcript))
        #expect(restored.entries.count == 1 && restored.entries[0].plainText == "A real introduction")
        #expect(restored.entries[0].isVisible(showDiagnostics: false))
    }

    @Test func reloadUpsertReplacesLoneIntroOrPreservesExistingChatHistory() {
        var introOnly = PiChatTranscript()
        introOnly.upsertPreparedAssistant(
            text: "First summary",
            model: "Selected",
            id: "intro-1",
            sourceTitle: "Article",
            sourceURL: "https://example.org/post",
            replaceExistingForSameURL: true
        )
        introOnly.upsertPreparedAssistant(
            text: "Reloaded summary",
            model: "Selected",
            id: "intro-2",
            sourceTitle: "Article",
            sourceURL: "https://example.org/post",
            replaceExistingForSameURL: true
        )
        #expect(introOnly.entries.count == 1)
        #expect(introOnly.entries[0].plainText == "Reloaded summary")

        var withHistory = PiChatTranscript()
        withHistory.upsertPreparedAssistant(
            text: "Original summary",
            model: "Selected",
            id: "intro-a",
            sourceTitle: "Article",
            sourceURL: "https://example.org/post",
            replaceExistingForSameURL: true
        )
        withHistory.appendLocalUserMessage(displayText: "Why does this matter?")
        withHistory.apply(.messageEnd(PiWireMessage(role: "assistant", text: "Because of caching.", blocks: [.text("Because of caching.")], stopReason: "stop")))
        withHistory.upsertPreparedAssistant(
            text: "Reloaded summary after chat",
            model: "Selected",
            id: "intro-b",
            sourceTitle: "Article",
            sourceURL: "https://example.org/post",
            replaceExistingForSameURL: true
        )
        #expect(withHistory.entries.count == 4)
        #expect(withHistory.entries[0].plainText == "Original summary")
        #expect(withHistory.entries[1].plainText == "Why does this matter?")
        #expect(withHistory.entries[2].plainText == "Because of caching.")
        #expect(withHistory.entries[3].plainText == "Reloaded summary after chat")
    }
}
