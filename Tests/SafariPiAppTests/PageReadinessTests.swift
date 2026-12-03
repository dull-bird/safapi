import Foundation
import Testing
import SafariPiCore
@testable import SafariPiApp

@MainActor private final class TransitionReadingBridge: ReadingObservationBridge {
    var preparationCalls = 0
    var transition = true
    var loading = false
    var hasReadableContent = true
    var explicitWaiting = false
    var denied = false
    var quietMs: Double = 2000.0
    var statusRevision = 0
    var statusPreparationID = "settled-preparation"
    var statusDocumentID = "settled-doc"
    var validationError: SafariContextError?
    var validationCalls = 0
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        if request["operation"] as? String == "reading_status" {
            validationCalls += 1
            if let validationError { throw validationError }
            return ["url": tab.url, "documentId": statusDocumentID, "preparationId": statusPreparationID, "revision": statusRevision]
        }
        guard request["operation"] as? String == "prepare_reading" else { return ["cancelled": true] }
        preparationCalls += 1
        if denied { throw SafariContextError.automationDenied }
        if transition { throw SafariContextError.pageTransition }
        return ["url": tab.url, "documentId": "settled-doc", "preparationId": "settled-preparation", "revision": 0,
                "quietMs": quietMs, "readyState": loading ? "loading" : "complete",
                "status": explicitWaiting ? "waiting" : "prepared", "video": NSNull(),
                "blocks": hasReadableContent ? [["text": "A complete meaningful Google result snippet about wing lift and deflecting air downwards."]] : []]
    }
}
@MainActor private final class SuspendedMetadataRefresh {
    private var completion: CheckedContinuation<Bool, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    func fetch() async -> Bool { await withCheckedContinuation { completion = $0; waiting?.resume(); waiting = nil } }
    func started() async { if completion == nil { await withCheckedContinuation { waiting = $0 } } }
    func finish() { completion?.resume(returning: true); completion = nil }
}
@MainActor struct PageReadinessTests {
    let tab = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "Google fixture", url: "https://www.google.com/search?q=wing+lift", host: "www.google.com", isActive: true)
    private func reader(_ bridge: TransitionReadingBridge) -> (ReadingCompanion, UserDefaults, String) {
        let name = "SafaPiReadiness." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let subject = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile"), memoryFile: root.appendingPathComponent("memory"))
        subject.globalObservation = true
        return (subject, defaults, name)
    }
    @Test func navigationIsWaitingNotHardFailureAndCanReadOnlyTheSettledBoundDocument() async {
        let bridge = TransitionReadingBridge(), t = Date()
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        await subject.prepare(tab, now: t)
        #expect(subject.waitingForPage && subject.readingFailure == nil && subject.snapshot.isEmpty)
        await subject.prepare(tab, now: t.addingTimeInterval(0.5))
        #expect(bridge.preparationCalls == 1)
        bridge.transition = false
        await subject.prepare(tab, now: t.addingTimeInterval(2))
        #expect(bridge.preparationCalls == 2 && !subject.waitingForPage)
        #expect(subject.snapshot["documentId"] as? String == "settled-doc")
    }
    @Test func readableLoadingBodyGetsOneBriefWaitThenAdmitsAndValidatesCurrentSnapshot() async throws {
        let bridge = TransitionReadingBridge(); bridge.transition = false; bridge.loading = true
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        subject.proactiveEnabled = true
        let t = Date()
        await subject.prepare(tab, now: t)
        #expect(subject.waitingForPage && subject.snapshot.isEmpty && bridge.preparationCalls == 1)
        await subject.prepare(tab, now: t.addingTimeInterval(0.5))
        #expect(bridge.preparationCalls == 1)
        await subject.prepare(tab, now: t.addingTimeInterval(1))
        #expect(bridge.preparationCalls == 2 && !subject.waitingForPage)
        #expect(!subject.snapshot.isEmpty && subject.preparationFollowupDelay == nil)
        #expect(subject.isLiveUpdatingPage)
        let frozen = try #require(subject.proactiveContext())
        #expect(frozen["liveUpdating"] as? Bool == true)
        #expect(await subject.validateProactiveContext(frozen))
    }
    @Test func explicitDocumentWaitingCannotBecomeReadableEvenWhenBlocksArePresent() async {
        let bridge = TransitionReadingBridge(); bridge.transition = false; bridge.loading = true; bridge.explicitWaiting = true
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        let t = Date()
        for second in [0.0, 1, 3, 7, 100] { await subject.prepare(tab, now: t.addingTimeInterval(second)) }
        #expect(bridge.preparationCalls == 4 && subject.snapshot.isEmpty && subject.preparationFollowupDelay == nil)
    }
    @Test func loadingExhaustionStopsAutomaticallyAndExplicitRetryResetsOnlyLocalReadiness() async {
        let bridge = TransitionReadingBridge(); bridge.transition = false; bridge.loading = true; bridge.hasReadableContent = false
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        let t = Date()
        for second in [0.0, 1, 3, 7, 100] { await subject.prepare(tab, now: t.addingTimeInterval(second)) }
        #expect(bridge.preparationCalls == 4 && subject.preparationFollowupDelay == nil && subject.snapshot.isEmpty)
        #expect(subject.friendlyStatus(url: tab.url) == "页面仍在更新，可点重新读取。")
        bridge.loading = false; bridge.hasReadableContent = true; subject.retryCurrentPage()
        await subject.prepare(tab)
        #expect(bridge.preparationCalls == 5 && !subject.snapshot.isEmpty)
    }
    @Test func permissionOrUnknownFailureDuringOpeningValidationLatchesBeforeAdmissionUntilExplicitRetry() async throws {
        for failure in [SafariContextError.javascriptFromAppleEventsDisabled, .executionFailed("Unknown execution fixture")] {
            let bridge = TransitionReadingBridge(); bridge.transition = false
            let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
            subject.proactiveEnabled = true
            await subject.prepare(tab)
            let frozen = try #require(subject.proactiveContext())
            bridge.validationError = failure
            let accepted = await subject.validateProactiveContext(frozen)
            #expect(!accepted && bridge.validationCalls == 1 && subject.readingFailure != nil)
            #expect(subject.snapshot.isEmpty && !subject.waitingForPage && !subject.automaticAIEnabled)
            for _ in 0..<3 {
                await subject.prepare(tab, now: Date().addingTimeInterval(100))
                let again = await subject.validateProactiveContext(frozen)
                #expect(!again && subject.proactiveContext() == nil)
            }
            #expect(bridge.preparationCalls == 1 && bridge.validationCalls == 1)
            bridge.validationError = nil; subject.retryCurrentPage(); await subject.prepare(tab)
            #expect(bridge.preparationCalls == 2 && subject.proactiveContext() != nil)
            // Validation failed before admission: no actual model attempt was charged.
            #expect(defaults.array(forKey: "SafaPi.proactiveAttempts") == nil)
        }
    }
    @Test func cancelledExplicitRetryDoesNotResumeAfterLateSuccessfulMetadata() async {
        let metadata = SuspendedMetadataRefresh(); var retries = 0
        let task = Task { await CurrentPageRetry.run(reacquire: metadata.fetch, retry: { retries += 1 }) }
        await metadata.started(); task.cancel(); metadata.finish(); await task.value
        #expect(retries == 0)
    }
    @Test func failedMetadataReacquisitionNeverRetriesReadableButStaleTabA() async {
        var registryTarget = tab
        let bridge = TransitionReadingBridge(); bridge.transition = false
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        await subject.prepare(tab)
        var retries = 0
        await CurrentPageRetry.run(reacquire: {
            // Actual active tab switched to B, but failed metadata acquisition retains A.
            subject.stopForMetadataError(.executionFailed("metadata fixture failure"))
            return false
        }, retry: { retries += 1; subject.retryCurrentPage() })
        await subject.prepare(registryTarget, now: Date().addingTimeInterval(100))
        #expect(retries == 0 && bridge.preparationCalls == 1 && subject.snapshot.isEmpty)
        await CurrentPageRetry.run(reacquire: {
            registryTarget = TrackedTabInfo(id: "1:2", windowId: 1, tabIndex: 2, title: "B", url: "https://example.org/B", host: "example.org", isActive: true)
            return true
        }, retry: { retries += 1; subject.retryCurrentPage() })
        await subject.prepare(registryTarget)
        #expect(retries == 1 && subject.snapshot["url"] as? String == registryTarget.url)
    }
    @Test func deniedDoesNotBecomeNavigationRetryAndItsReasonIsVisible() async {
        let bridge = TransitionReadingBridge(); bridge.denied = true
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        await subject.prepare(tab); await subject.prepare(tab, now: Date().addingTimeInterval(100))
        #expect(bridge.preparationCalls == 1 && !subject.waitingForPage)
        #expect(subject.readingFailure?.contains("自动化") == true && subject.preparationFollowupDelay == nil)
    }

    @Test func continuouslyUpdatingDynamicPageDoesNotStallAndDeliversLiveSnapshot() async throws {
        let bridge = TransitionReadingBridge()
        bridge.transition = false
        bridge.loading = false
        bridge.quietMs = 120.0 // Page DOM mutates continuously (< 1000ms quiet)
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        subject.proactiveEnabled = true

        let t = Date()
        // First check gives a brief 1s settle chance
        await subject.prepare(tab, now: t)
        #expect(subject.waitingForPage && subject.snapshot.isEmpty && !subject.isLiveUpdatingPage)

        // Second check sees the page is still actively updating with readable content -> accepts live snapshot!
        await subject.prepare(tab, now: t.addingTimeInterval(1.1))
        #expect(!subject.waitingForPage)
        #expect(subject.isLiveUpdatingPage)
        #expect(!subject.snapshot.isEmpty)
        #expect(subject.friendlyStatus(url: tab.url) == "页面持续更新中，已先读取目前内容。")
        #expect(subject.modelContext(url: tab.url).contains("liveUpdating"))

        // Proactive context validates even if live DOM updates advance revision on the same document!
        let frozen = try #require(subject.proactiveContext())
        #expect(frozen["liveUpdating"] as? Bool == true)
        bridge.statusRevision = 42
        let valid = await subject.validateProactiveContext(frozen)
        #expect(valid)
    }

    @Test func settledPageWithLazyWidgetRevisionOrHashAnchorStillValidatesProactiveContext() async throws {
        let bridge = TransitionReadingBridge()
        bridge.transition = false
        bridge.loading = false
        bridge.quietMs = 2000.0
        let anchorTab = TrackedTabInfo(id: "1:1", windowId: 1, tabIndex: 1, title: "KB Page", url: "https://docs.example.org/kb/guide.html#_9", host: "docs.example.org", isActive: true)
        let (subject, defaults, name) = reader(bridge); defer { defaults.removePersistentDomain(forName: name) }
        subject.proactiveEnabled = true

        await subject.prepare(anchorTab)
        #expect(!subject.isLiveUpdatingPage && !subject.snapshot.isEmpty)
        let frozen = try #require(subject.proactiveContext())

        // Lazy widgets (e.g. Giscus comments/lazy images) increment DOM revision during the 5s model call:
        // same documentId + preparationId + sameDocumentURL MUST still validate!
        bridge.statusRevision = 3
        let validAfterRevision = await subject.validateProactiveContext(frozen)
        #expect(validAfterRevision)

        // Anchor jump on the same document (#_9 -> #_10) MUST also validate!
        var movedFrozen = frozen
        movedFrozen["url"] = "https://docs.example.org/kb/guide.html#_10"
        let validAfterHash = await subject.validateProactiveContext(movedFrozen)
        #expect(validAfterHash)

        // Root replacement triggers refresh on initial attempts (returns false when allowRootReplacement == false),
        // but succeeds on the final live retry when documentId and URL still match; different documentId always fails!
        bridge.statusPreparationID = "remounted-spa-root"
        #expect(await subject.validateProactiveContext(frozen, allowRootReplacement: false) == false)
        #expect(await subject.validateProactiveContext(frozen, allowRootReplacement: true) == true)
        bridge.statusDocumentID = "different-navigated-doc"
        #expect(await subject.validateProactiveContext(frozen, allowRootReplacement: true) == false)
    }

    @Test func earlyIntroExitAndCoordinatorCancelNeverLeaveStaleSettlingStatus() async {
        let suite = "SafaPiReadiness." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safapi-proactive-" + UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let preferences = CompanionPreferences(defaults: defaults)
        let bridge = AppleEventsSafariBridge()
        let companion = ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("p.json"), memoryFile: root.appendingPathComponent("m.json"))
        let tabs = SafariTabMonitor(bridge: bridge, tracker: SafariWindowTracker(), preferences: preferences, companion: companion)
        let backend = PiRpcClient(preferences: preferences, conversations: ConversationArchive(root: root.appendingPathComponent("c")))
        backend.disableChildLaunch = true
        backend.onProactiveStatus = { [weak companion] text in companion?.setProactiveStatus(text) }

        companion.setProactiveStatus("正在等待页面稳定…")
        await backend.prepareCompanionIntro(scope: "standalone")
        #expect(companion.proactiveStatus == "正在连接模型…")

        backend.seedFixtureNativeBinding(scope: "standalone")
        backend.seedFixtureTranscript { $0.appendLocalUserMessage(displayText: "Already talking") }
        companion.setProactiveStatus("正在等待页面稳定…")
        await backend.prepareCompanionIntro(scope: "standalone")
        #expect(companion.proactiveStatus == "")

        let coordinator = ProactiveLearningCoordinator(tabs: tabs, backend: backend)
        coordinator.cancel()
        #expect(companion.proactiveStatus == "")
    }
}
