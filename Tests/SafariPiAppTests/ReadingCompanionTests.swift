import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor private final class FakeReadingBridge: ReadingObservationBridge {
    var requests = 0
    var preparations = 0
    var revision = 0
    var fails = false
    var text = "whole article"
    var returnedURL: String?
    var operations: [String] = []
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        requests += 1
        let op = request["operation"] as? String ?? ""
        operations.append(op)
        if fails { throw SafariContextError.automationDenied }
        if op == "prepare_reading" { preparations += 1 }
        if op == "highlights_set" {
            let items = request["items"] as? [[String: String]] ?? []
            return ["url": returnedURL ?? tab.url, "documentId": "fixture", "applied": items.count, "skipped": 0]
        }
        if op == "highlights_clear" {
            return ["url": returnedURL ?? tab.url, "documentId": "fixture", "cleared": true]
        }
        return ["url": returnedURL ?? tab.url, "documentId": "fixture", "revision": revision, "quietMs": 2000.0,
                "blocks": [["elementId": "e1", "text": text]], "outline": ["Topic"], "characters": 13]
    }
}
@MainActor private final class CleanupOrderingBridge: ReadingObservationBridge {
    var events: [String] = []
    var preparations = 0
    var hold = false
    let started = AsyncStream<Void>.makeStream()
    var release: CheckedContinuation<Void, Never>?
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        let operation = request["operation"] as? String ?? ""
        events.append(operation + "-start")
        if operation == "reading_cancel", hold {
            await withCheckedContinuation { continuation in release = continuation; started.continuation.yield(()) }
        }
        if operation == "prepare_reading" { preparations += 1 }
        events.append(operation + "-end")
        return ["url": tab.url, "documentId": "doc", "preparationId": "prepare", "revision": 0,
                "blocks": [["text": "bounded fixture"]], "quietMs": 2000.0]
    }
}
@MainActor private func isolatedReader(bridge: any ReadingObservationBridge, defaults: UserDefaults) -> ReadingCompanion {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))
}
@MainActor struct ReadingCompanionTests {
    @Test func sameURLReplacementAwaitsRetiringCleanupBeforeStartingNewPreparation() async {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = CleanupOrderingBridge()
        let subject = isolatedReader(bridge: bridge, defaults: defaults)
        subject.globalObservation = true
        #expect(subject.friendlyStatus(url: tab.url) == "等待读取这页。")
        await subject.prepare(tab)
        bridge.events = []; bridge.hold = true
        subject.reset()
        var iterator = bridge.started.stream.makeAsyncIterator()
        await iterator.next()
        let replacement = Task { await subject.prepare(tab) }
        await Task.yield()
        #expect(bridge.preparations == 1)
        bridge.hold = false; bridge.release?.resume(); bridge.release = nil
        await replacement.value
        #expect(bridge.preparations == 2)
        let cleanupEnd = bridge.events.firstIndex(of: "caption_cancel-end")!
        let prepareStart = bridge.events.firstIndex(of: "prepare_reading-start")!
        #expect(cleanupEnd < prepareStart)
        #expect(subject.friendlyStatus(url: tab.url) == "正文已就绪。")
        #expect(!subject.preparing)
    }
    private var tab: TrackedTabInfo { .init(id: "1:1", windowId: 1, tabIndex: 1, title: "Fixture", url: "https://example.com/article", host: "example.com", isActive: true) }
    @Test func pureFragmentDifferenceIsReadableButChangedDocumentURLIsNotAccepted() async {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = FakeReadingBridge()
        let subject = isolatedReader(bridge: bridge, defaults: defaults)
        subject.globalObservation = true; bridge.returnedURL = tab.url + "#section"
        await subject.prepare(tab)
        #expect(subject.snapshot["url"] as? String == tab.url)
        #expect(subject.snapshot["observedDocumentURL"] as? String == tab.url + "#section")
        #expect(subject.friendlyStatus(url: tab.url) == "正文已就绪。")
        subject.reset(); bridge.returnedURL = "https://example.com/different-document"
        await subject.prepare(tab)
        #expect(subject.snapshot.isEmpty && !subject.preparing)
        #expect(subject.friendlyStatus(url: tab.url) == "正在等页面加载稳定…")
    }

    @Test func globalChoicePauseAndExclusionsPersistWithoutEnablingMemory() async {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = FakeReadingBridge()
        let reader = isolatedReader(bridge: bridge, defaults: defaults)
        await reader.prepare(tab)
        #expect(bridge.requests == 0)
        reader.globalObservation = true
        await reader.prepare(tab)
        await reader.prepare(tab)
        #expect(bridge.preparations == 1)
        #expect(!reader.remembers)
        reader.excludeSite(tab.url)
        let restored = isolatedReader(bridge: bridge, defaults: defaults)
        #expect(restored.globalObservation && !restored.allows(tab.url))
        restored.paused = true
        #expect(isolatedReader(bridge: bridge, defaults: defaults).paused)
        restored.globalObservation = false
        #expect(!restored.allows("https://other.example.org/"))
    }
    @Test func stablePageIsPreparedOnceAndOnlyActualChangesReprepare() async {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = FakeReadingBridge()
        let reader = isolatedReader(bridge: bridge, defaults: defaults)
        reader.globalObservation = true
        let start = Date()
        await reader.prepare(tab, now: start)
        for second in 1...90 { await reader.prepare(tab, now: start.addingTimeInterval(Double(second))) }
        #expect(bridge.preparations == 1)
        #expect(reader.revisionChecks == 3)
        bridge.revision = 1; bridge.text = "revised article"
        await reader.prepare(tab, now: start.addingTimeInterval(120))
        #expect(bridge.preparations == 2)
        #expect(reader.snapshot["revision"] as? Int == 1)
        #expect(reader.revisions.notes.last?.previous == "whole article")
        #expect(reader.revisions.notes.last?.current == "revised article")
        #expect(reader.hint == nil)
        #expect(reader.friendlyStatus(url: tab.url) == "正文已就绪。")
    }
    @Test func errorDoesNotRetryUntilExplicitResetAndInactiveReadsAreSkipped() async {
        let name = "SafaPiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = FakeReadingBridge()
        let reader = isolatedReader(bridge: bridge, defaults: defaults)
        reader.globalObservation = true
        await reader.prepare(tab, mayContinue: { false })
        #expect(bridge.requests == 0)
        bridge.fails = true
        await reader.prepare(tab)
        await reader.prepare(tab)
        #expect(bridge.requests == 1)
        bridge.fails = false
        reader.reset()
        await reader.prepare(tab)
        #expect(bridge.preparations == 1 && !reader.snapshot.isEmpty)
        reader.suspendForPerformance("sustained_cpu")
        #expect(!reader.allows(tab.url) && reader.snapshot.isEmpty)
        reader.resumeAfterPerformancePause()
        #expect(reader.allows(tab.url))
    }
    @Test func inspectionCanLoadOldMemoryWithoutEnablingSaving() throws {
        let name = "SafaPiTests." + UUID().uuidString, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("memory.json")
        var memory = CompanionMemoryStore(file: file)
        try memory.record(url: tab.url, title: "Source", text: "Existing saved memory", kind: "reading")
        let reader = ReadingCompanion(bridge: FakeReadingBridge(), defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: file)
        #expect(!reader.remembers && reader.memoryEntries.isEmpty)
        reader.refreshMemoryForInspection()
        #expect(!reader.remembers && reader.memoryEntries.count == 1)
    }
    @Test func corruptMemoryIsNeverOverwrittenByAutomaticPreparationOrDiscussion() async throws {
        let name = "SafaPiTests." + UUID().uuidString, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("memory.json"), original = Data("CORRUPT_OR_UNKNOWN_ORIGINAL".utf8)
        try original.write(to: file)
        defaults.set(true, forKey: "SafaPi.remembers")
        let reader = ReadingCompanion(bridge: FakeReadingBridge(), defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: file)
        reader.globalObservation = true
        await reader.prepare(tab)
        reader.rememberDiscussion(url: tab.url, question: "Question", answer: "Answer")
        #expect(try Data(contentsOf: file) == original)
        #expect(!reader.snapshot.isEmpty && reader.learningError != nil)
        reader.forgetMemory()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
    @Test func proactiveSendingIsANewExplicitChoiceAndDeduplicatesPerPageWithoutQuotaLock() async throws {
        let name = "SafaPiTests." + UUID().uuidString, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let bridge = FakeReadingBridge(); bridge.text = String(repeating: "Relevant whole-page evidence. ", count: 12)
        let reader = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))
        reader.globalObservation = true; await reader.prepare(tab)
        #expect(!reader.proactiveEnabled && reader.proactiveContext() == nil)
        reader.proactiveEnabled = true
        reader.saveLearningProfile(goals: "Understand causes", interests: "Physics")
        #expect(reader.proactiveContext()?["scope"] as? String == "standalone")
        #expect(reader.admitProactiveAttempt())
        #expect(!reader.admitProactiveAttempt())
        let otherTab = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "Other", url: "https://example.org/second", host: "example.org", isActive: true)
        await reader.prepare(otherTab)
        #expect(reader.admitProactiveAttempt())
        #expect(!reader.admitProactiveAttempt())
        let restored = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))
        await restored.prepare(tab)
        #expect(restored.learningProfile.goals == "Understand causes")
        #expect(restored.admitProactiveAttempt())
        restored.paused = true; #expect(restored.proactiveContext() == nil)
    }

    @Test func pageHighlightsProvideCandidatesApplyWithDocumentFenceAndClearWhenDisabled() async throws {
        let name = "SafaPiTests." + UUID().uuidString, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let bridge = FakeReadingBridge()
        bridge.text = String(repeating: "Detailed documentation explanation about TTL and caching behavior. ", count: 3)
        let reader = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))
        let docsTab = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "Caching Docs", url: "https://docs.example.org/guide/cache", host: "docs.example.org", isActive: true)
        reader.globalObservation = true
        reader.proactiveEnabled = true
        await reader.prepare(docsTab)
        let context = try #require(reader.proactiveContext())
        #expect(context["siteType"] as? String == "docs")
        let candidates = try #require(context["highlightCandidates"] as? [[String: String]])
        #expect(candidates.first?["elementId"] == "e1")

        let stale = try await reader.applyPageHighlights(documentID: "wrong", items: [["elementId": "e1", "quote": "TTL and caching", "note": "重要参数", "kind": "key"]], scope: "standalone")
        #expect(stale == 0 && reader.activeHighlightsCount == 0)

        let applied = try await reader.applyPageHighlights(documentID: "fixture", items: [["elementId": "e1", "quote": "TTL and caching", "note": "重要参数", "kind": "key"]], scope: "standalone")
        #expect(applied == 1 && reader.activeHighlightsCount == 1)

        reader.pageHighlightsEnabled = false
        for _ in 0..<20 {
            if bridge.operations.contains("highlights_clear") { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reader.activeHighlightsCount == 0 && bridge.operations.contains("highlights_clear"))
        #expect(reader.proactiveContext()?["highlightCandidates"] == nil)
    }

    @Test func performanceSafetyPauseShowsSpecificReasonAndRetryResumesProtection() async {
        let name = "SafaPiTests." + UUID().uuidString, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let bridge = FakeReadingBridge()
        let reader = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))
        reader.globalObservation = true
        var protectionResets = 0
        reader.onPerformanceResumeRequested = { protectionResets += 1 }
        reader.suspendForPerformance("memory_budget")
        #expect(reader.friendlyStatus(url: tab.url).contains("内存占用偏高"))
        reader.retryCurrentPage()
        #expect(protectionResets == 1 && reader.safetyPauseReason == nil)
        await reader.prepare(tab)
        #expect(reader.friendlyStatus(url: tab.url) == "正文已就绪。")
    }

    @Test func friendlyStatusDistinguishesLocalSensitiveExcludedAndDisabledReasons() {
        let name = "SafaPiTests." + UUID().uuidString, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }
        let reader = ReadingCompanion(bridge: FakeReadingBridge(), defaults: defaults, profileFile: root.appendingPathComponent("profile.json"), memoryFile: root.appendingPathComponent("memory.json"))

        #expect(reader.friendlyStatus(url: "https://example.org/article") == "自动读取未开启（可在设置开启）。")
        reader.globalObservation = true
        #expect(reader.friendlyStatus(url: "http://localhost:4173") == "本地或非公开页面不自动读取。")
        #expect(reader.friendlyStatus(url: "https://mail.google.com/mail/u/0/") == "隐私保护：登录、邮件或含凭证页面不自动读取。")
        reader.excludeSite("https://example.org/article")
        #expect(reader.friendlyStatus(url: "https://example.org/article") == "此网站已设为不自动读取。")
    }

    @Test func emptyBodyFormPageDoesNotTriggerProactiveOverviewJustBecauseTitleIsNonEmpty() async throws {
        let name = "SafaPiTests." + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: root) }

        let bridge = FakeReadingBridge()
        bridge.text = ""
        let reader = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )
        reader.globalObservation = true
        reader.proactiveEnabled = true

        let formTab = TrackedTabInfo(
            id: "1:9",
            windowId: 1,
            tabIndex: 9,
            title: "Contact Sales Form",
            url: "https://httpbin.org/forms/post",
            host: "httpbin.org",
            isActive: true
        )
        await reader.prepare(formTab)
        #expect(reader.proactiveContext() == nil)

        bridge.revision = 1
        bridge.text = "Detailed readable body text that exceeds sixteen characters."
        await reader.prepare(formTab, now: Date().addingTimeInterval(120))
        #expect(reader.proactiveContext() != nil)
    }
}
