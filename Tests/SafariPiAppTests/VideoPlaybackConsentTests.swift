import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor private final class VideoPlaybackBridge: ReadingObservationBridge {
    var operations: [String] = []
    var lastDanmakuRequest: [String: Any]?
    var timelineDanmakuFlags: [Bool] = []
    var playing = false
    var source = "media-one"
    var document = "video-document"
    var planStatus = "ready"
    var playbackError: SafariContextError?
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        let operation = request["operation"] as? String ?? ""
        operations.append(operation)
        var data: [String: Any] = ["url": tab.url, "documentId": document, "preparationId": "prep", "revision": 0, "quietMs": 2000.0]
        switch operation {
        case "playback_status":
            if let playbackError { throw playbackError }
            data["playing"] = playing; data["source"] = source; data["playerID"] = "player-main"
        case "prepare_reading":
            data["video"] = ["paused": !playing]; data["blocks"] = [["text": String(repeating: "Private ordinary page prose. ", count: 10)]]
        case "timeline_poll", "timeline_plan", "timeline_start":
            if let flag = request["danmakuEnabled"] as? Bool { timelineDanmakuFlags.append(flag) }
            data["planId"] = "plan"; data["status"] = planStatus; data["currentTime"] = 1.0; data["paused"] = !playing
            data["entries"] = [["id": "cue", "start": 10.0, "end": 14.0, "revealAt": 14.0, "evidence": "Existing aligned caption"]]
        case "danmaku_send":
            lastDanmakuRequest = request
            data["sent"] = (request["items"] as? [[String: Any]])?.count ?? 0
            data["localOnly"] = true
        case "danmaku_clear":
            data["cleared"] = true
        default: break
        }
        return data
    }
}
@MainActor struct VideoPlaybackConsentTests {
    private func tab(_ url: String) -> TrackedTabInfo {
        .init(id: "1:1", windowId: 1, tabIndex: 1, title: "Video", url: url, host: URL(string: url)!.host!, isActive: true)
    }
    private func reader(_ bridge: VideoPlaybackBridge, _ defaults: UserDefaults) -> ReadingCompanion {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return ReadingCompanion(bridge: bridge, defaults: defaults, profileFile: root.appendingPathComponent("profile"), memoryFile: root.appendingPathComponent("memory"))
    }
    @Test func defaultGrantProbesOnlyThenActivatesAfterPlayAndUploadsVideoEvidenceOnly() async throws {
        let name = "VideoPlaybackTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        let detail = tab("https://youtube.com/watch?v=abcdefghijk")
        #expect(subject.videoTimelineEnabled && subject.videoAIEnabled && !subject.proactiveEnabled)
        #expect(!subject.allows(detail.url))
        await subject.prepare(detail)
        #expect(bridge.operations == ["playback_status"])
        #expect(!subject.videoActivated && subject.snapshot.isEmpty && subject.proactiveContext() == nil)
        bridge.playing = true
        await subject.prepare(detail)
        #expect(subject.videoActivated && subject.hasVideo && subject.allowsVideoPreparation(detail.url))
        #expect(!subject.allows(detail.url)) // Does not authorize webpage/icons/manual context implicitly.
        // Other local test suites may occupy MainActor; wait for observable readiness, not a wall-clock guess.
        for _ in 0..<100 {
            if subject.proactiveContext()?["videoPlan"] != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let context = subject.proactiveContext()
        #expect(context?["preparationKind"] as? String == "video")
        #expect(context?["videoPlan"] != nil)
        #expect(context?["excerpts"] == nil && context?["outline"] == nil && context?["profile"] == nil)
        bridge.playing = false
        await subject.prepare(detail)
        #expect(subject.videoActivated) // Pause after first real play retains current document.
        bridge.source = "new-source"
        await subject.prepare(detail)
        #expect(!subject.videoActivated && subject.snapshot.isEmpty)
        await subject.prepare(detail)
        #expect(!subject.videoActivated && subject.snapshot.isEmpty) // New source starts paused.
        bridge.playing = true
        await subject.prepare(detail)
        #expect(subject.videoActivated)
        bridge.document = "replacement-document"
        await subject.prepare(detail)
        #expect(!subject.videoActivated && subject.snapshot.isEmpty)
        subject.reset()
    }
    @Test func videoOpeningIsReadyBeforeCaptionsAndRejectsChangedSourceBeforeUpload() async {
        let name = "VideoPlaybackTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        bridge.playing = true; bridge.planStatus = "loading"
        var readyCount = 0; subject.onSnapshotReady = { readyCount += 1 }
        let detail = tab("https://youtube.com/watch?v=abcdefghijk")
        await subject.prepare(detail)
        let frozen = subject.proactiveContext()
        #expect(readyCount > 0 && frozen != nil && frozen?["videoPlan"] == nil)
        let valid = await subject.validateProactiveContext(frozen!)
        #expect(valid)
        bridge.source = "paused-replacement"; bridge.playing = false
        let invalid = await subject.validateProactiveContext(frozen!)
        #expect(!invalid)
        subject.reset()
    }
    @Test func savedOffPauseExclusionPerformanceAndRevocationOverrideDefault() async {
        let name = "VideoPlaybackTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "SafaPi.videoTimelineEnabled"); defaults.set(false, forKey: "SafaPi.videoAIEnabled")
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        let detail = tab("https://www.bilibili.com/video/BV1xx411c7mD")
        #expect(!subject.videoTimelineEnabled && !subject.videoAIEnabled)
        await subject.prepare(detail); #expect(bridge.operations.isEmpty)
        subject.videoTimelineEnabled = true; subject.paused = true
        await subject.prepare(detail); #expect(bridge.operations.isEmpty)
        subject.paused = false; subject.excludeSite(detail.url)
        await subject.prepare(detail); #expect(bridge.operations.isEmpty)
        subject.excludedHosts = []; subject.suspendForPerformance("test")
        await subject.prepare(detail); #expect(bridge.operations.isEmpty)
        subject.resumeAfterPerformancePause(); bridge.playing = true
        await subject.prepare(detail); #expect(subject.videoActivated && !subject.automaticAIEnabled)
        subject.videoAIEnabled = true; subject.videoTimelineEnabled = false
        #expect(!subject.videoActivated && subject.proactiveContext() == nil)
        let restored = reader(bridge, defaults)
        #expect(!restored.videoTimelineEnabled && restored.videoAIEnabled && !restored.proactiveEnabled)
        subject.reset()
    }
    @Test func initialPlaybackPermissionAndUnknownFailuresLatchWithoutFallingThroughToBodyReads() async {
        for ordinary in [false, true] {
            for error in [SafariContextError.javascriptFromAppleEventsDisabled, .executionFailed("unknown probe fixture")] {
                let name = "ProbeErrors." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
                defer { defaults.removePersistentDomain(forName: name) }
                let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
                subject.globalObservation = ordinary
                let detail = tab("https://youtube.com/watch?v=abcdefghijk")
                bridge.playbackError = error
                for second in [0.0, 10, 50, 100] { await subject.prepare(detail, now: Date().addingTimeInterval(second)) }
                #expect(bridge.operations.filter { $0 == "playback_status" }.count == 1)
                #expect(!bridge.operations.contains("prepare_reading") && !bridge.operations.contains("caption_start"))
                #expect(!subject.videoActivated && subject.readingFailure != nil && subject.preparationFollowupDelay == nil)
                #expect(subject.friendlyStatus(url: detail.url) == error.localizedDescription)
                bridge.playbackError = nil; subject.retryCurrentPage(); await subject.prepare(detail)
                #expect(bridge.operations.filter { $0 == "playback_status" }.count == 2)
            }
        }
    }
    @Test func initialPlaybackNavigationHasFiniteFollowups() async {
        let name = "ProbeTransitions." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults), now = Date()
        bridge.playbackError = .pageTransition
        let detail = tab("https://youtube.com/watch?v=abcdefghijk")
        for second in [0.0, 1, 3, 7, 100] { await subject.prepare(detail, now: now.addingTimeInterval(second)) }
        #expect(bridge.operations.filter { $0 == "playback_status" }.count == 4)
        #expect(subject.waitingForPage && subject.preparationFollowupDelay == nil && subject.readingFailure == nil)
        #expect(!bridge.operations.contains("prepare_reading") && !subject.videoActivated)
    }
    @Test func inlineArticleFlagNeverLeaksIntoPlayingSearchPreviewOnAnotherTarget() async {
        for enabled in [false, true] {
            let name = "ArticleToSearch." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
            subject.globalObservation = true; subject.proactiveEnabled = enabled
            await subject.prepare(tab("https://example.org/article"))
            let before = bridge.operations.count
            bridge.playing = true
            let results = tab("https://www.google.com/search?q=wing+lift")
            await subject.prepare(results); await subject.prepare(results)
            let searchOps = bridge.operations.dropFirst(before)
            #expect(!searchOps.contains("playback_status") && !searchOps.contains("caption_start") && !searchOps.contains("timeline_start"))
            #expect(!subject.videoActivated && !subject.hasVideo)
            #expect(subject.proactiveContext()?["preparationKind"] == nil)
            #expect((subject.proactiveContext() != nil) == enabled)
        }
    }
    @Test func inlineUnplayedVideoDoesNotVetoIndependentlyAuthorizedArticleOpening() async {
        let name = "ArticlePreviewTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        subject.globalObservation = true; subject.proactiveEnabled = true
        await subject.prepare(tab("https://example.org/article"))
        #expect(!subject.videoActivated && subject.automaticAIEnabled && subject.proactiveContext()?["preparationKind"] == nil)
        subject.proactiveEnabled = false
        #expect(subject.proactiveContext() == nil)
    }
    @Test func searchResultVideoPreviewsDoNotDisableOrdinaryAuthorizedProactiveReadingOrActivateVideo() async {
        let name = "SearchPreviewTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        subject.globalObservation = true; subject.proactiveEnabled = true
        let results = tab("https://www.google.com/search?q=why+airplanes+fly")
        await subject.prepare(results)
        #expect(!subject.videoActivated && !subject.hasVideo && subject.automaticAIEnabled)
        #expect(subject.proactiveContext()?["preparationKind"] == nil && subject.proactiveContext()?["excerpts"] != nil)
        bridge.playing = true
        await subject.prepare(results)
        #expect(!bridge.operations.contains("playback_status") && !bridge.operations.contains("caption_start"))
        #expect(!subject.videoActivated && subject.proactiveContext() != nil)
        subject.paused = true
        #expect(subject.proactiveContext() == nil)
    }
    @Test func homeFeedsNeverProbeAndGenericPlayersRequireIndependentReadingPermission() async {
        let name = "VideoPlaybackTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        bridge.playing = true
        for url in ["https://youtube.com/", "https://youtube.com/feed/subscriptions", "https://bilibili.com/", "https://bilibili.com/v/dynamic", "https://example.org/lesson"] { await subject.prepare(tab(url)) }
        #expect(bridge.operations.isEmpty)
        subject.globalObservation = true
        await subject.prepare(tab("https://youtube.com/feed/subscriptions"))
        #expect(!bridge.operations.contains("playback_status") && !bridge.operations.contains("caption_start"))
        #expect(!subject.hasVideo && !subject.videoActivated)
        let generic = tab("https://example.org/lesson")
        await subject.prepare(generic)
        #expect(!subject.videoActivated && !subject.hasVideo && subject.proactiveContext() == nil)
        await subject.prepare(generic)
        #expect(subject.videoActivated && subject.hasVideo)
        subject.globalObservation = false
        #expect(!subject.videoActivated && subject.proactiveContext() == nil)
    }

    @Test func localDanmakuPropagatesToggleSendsOnlyWhenActivatedAndClearsWhenDisabled() async throws {
        let name = "VideoDanmakuTests." + UUID().uuidString, defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let bridge = VideoPlaybackBridge(), subject = reader(bridge, defaults)
        let detail = tab("https://www.bilibili.com/video/BV1xx411c7mD")
        #expect(subject.videoDanmakuEnabled)
        #expect(!(await subject.sendLocalDanmaku(text: "未激活不应发送")))

        bridge.playing = true
        await subject.prepare(detail)
        for _ in 0..<60 {
            if !bridge.timelineDanmakuFlags.isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(bridge.timelineDanmakuFlags.first == true)
        #expect(await subject.sendLocalDanmaku(text: "这句切入很赞", style: "insight"))
        #expect(bridge.lastDanmakuRequest?["expectedPlayback"] != nil)

        subject.videoDanmakuEnabled = false
        for _ in 0..<25 {
            if bridge.operations.contains("danmaku_clear") { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(bridge.operations.contains("danmaku_clear"))
        subject.reset()
    }
}
