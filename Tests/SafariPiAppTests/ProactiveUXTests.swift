import Foundation
import Testing
@testable import SafariPiApp
import SafariPiCore

@MainActor private final class ProactiveUXBridge: ReadingObservationBridge {
    var playing = false
    var documentID = "doc-1"
    var exportCalls = 0
    var lastSeekSeconds: Double?
    var nativeChapters: [[String: Any]] = [["start": 0.0, "text": "Intro"]]
    var customCues: [[String: Any]]?
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        let operation = request["operation"] as? String ?? ""
        var data: [String: Any] = [
            "url": tab.url,
            "documentId": documentID,
            "preparationId": "prep-1",
            "revision": 0,
            "quietMs": 2000.0
        ]
        let cues = customCues ?? [
            ["start": 5.0, "end": 12.0, "text": "First aligned subtitle segment"],
            ["start": 12.5, "end": 18.0, "text": "Second line for external agent"]
        ]
        switch operation {
        case "playback_status":
            data["playing"] = playing
            data["source"] = "media-1"
            data["playerID"] = "player-1"
        case "prepare_reading":
            data["video"] = ["paused": !playing]
            data["blocks"] = [["elementId": "e1", "text": "Bilibili video title and description sample."]]
        case "caption_start":
            data["status"] = "ready"
            data["totalCues"] = cues.count
            data["trackLabel"] = "中文（自动生成）"
            data["needLogin"] = false
            data["chapters"] = nativeChapters
        case "caption_export":
            exportCalls += 1
            data["ok"] = true
            data["title"] = "Sample Bilibili Talk"
            data["trackLabel"] = "中文（自动生成）"
            data["totalCues"] = cues.count
            data["chapters"] = nativeChapters
            data["cues"] = cues
        case "video_seek":
            let sec = (request["seconds"] as? NSNumber)?.doubleValue ?? (request["seconds"] as? Double) ?? 0
            lastSeekSeconds = sec
            data["currentTime"] = sec
            data["duration"] = 240.0
            data["paused"] = !playing
        case "timeline_start", "timeline_poll", "timeline_plan":
            data["planId"] = "plan-1"
            data["status"] = "ready"
            data["currentTime"] = 1.0
            data["duration"] = 240.0
            data["paused"] = !playing
            data["entries"] = [
                ["id": "cue-1", "start": 5.0, "end": 12.0, "revealAt": 12.0, "evidence": "First aligned subtitle segment"]
            ]
        case "timeline_set":
            let entries = request["entries"] as? [[String: Any]] ?? []
            data["planId"] = "plan-1"
            data["status"] = "ready"
            data["currentTime"] = 1.0
            data["paused"] = !playing
            data["updated"] = entries.count
            data["entries"] = entries.enumerated().map { _, row in
                [
                    "id": row["id"] ?? "cue-1",
                    "start": 5.0,
                    "end": 12.0,
                    "revealAt": 12.0
                ]
            }
        default:
            break
        }
        return data
    }
}

@MainActor struct ProactiveUXTests {
    @Test func pausedBilibiliDetailShowsClearPlayToUnlockCopyAndCancelledIntroCanRetry() async throws {
        let suite = "SafaPiProactiveUX." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let bridge = ProactiveUXBridge()
        let companion = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )
        let bili = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Test Bilibili Video",
            url: "https://www.bilibili.com/video/BV1xx411c7mD",
            host: "www.bilibili.com",
            isActive: true
        )

        #expect(companion.friendlyStatus(url: bili.url) == "已识别 哔哩哔哩 视频，点播放后开启伴读与弹幕提示。")
        defaults.set(AppLanguage.en.rawValue, forKey: AppLanguage.defaultsKey)
        #expect(companion.friendlyStatus(url: bili.url) == "Bilibili video detected; hit play for notes & danmaku.")
        defaults.set(AppLanguage.zhHans.rawValue, forKey: AppLanguage.defaultsKey)

        bridge.playing = true
        await companion.prepare(bili)
        #expect(companion.videoActivated)
        #expect(companion.admitProactiveAttempt())
        #expect(!companion.admitProactiveAttempt())

        companion.forgetProactiveAttempt(scope: "standalone", url: bili.url)
        #expect(companion.admitProactiveAttempt())

        let applied = try await companion.applyVideoPrompts(
            planID: "plan-1",
            documentID: "doc-1",
            entries: [["id": "cue-1", "message": "核心知识点在这里"]],
            scope: "standalone"
        )
        #expect(applied)
        #expect(companion.videoAIUpdatedCount == 1)
        #expect(companion.videoStatus.contains("1 条 AI 重点弹幕"))
        #expect(companion.captionCueCount == 2)
        #expect(companion.captionTrackLabel == "中文（自动生成）")

        let exported = try #require(await companion.exportSubtitles(format: .timestampedMarkdown))
        #expect(exported.cueCount == 2)
        #expect(exported.text.contains("# Sample Bilibili Talk"))
        #expect(exported.text.contains("[0:05] First aligned subtitle segment"))
        #expect(exported.text.contains("[0:12] Second line for external agent"))
    }

    @Test func transcriptAndBackendAllowProactiveIntroOnNewPageInSharedScope() {
        let suite = "SafaPiProactiveScope." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }

        let backend = PiRpcClient(preferences: CompanionPreferences(defaults: defaults), conversations: ConversationArchive(root: folder))
        backend.disableChildLaunch = true
        defer { backend.stop() }

        let firstURL = "https://example.org/first"
        let secondURL = "https://example.org/second"

        backend.seedFixtureTranscript { transcript in
            transcript.appendLocalUserMessage(
                displayText: "解释第一页",
                attachments: [ChatAttachmentSummary(id: "att-1", label: "First", detail: firstURL, kind: .tabLink)]
            )
            transcript.appendPreparedAssistant(
                text: "第二页导读",
                model: "Test",
                id: "intro-2",
                sourceTitle: "Second",
                sourceURL: secondURL
            )
        }

        #expect(backend.hasActiveUserConversation)
        #expect(backend.shouldSuppressProactiveIntro(forURL: nil))
        #expect(backend.shouldSuppressProactiveIntro(forURL: firstURL))
        #expect(backend.shouldSuppressProactiveIntro(forURL: secondURL))
        #expect(!backend.shouldSuppressProactiveIntro(forURL: firstURL, allowReloadRefresh: true))
        #expect(!backend.shouldSuppressProactiveIntro(forURL: "https://example.org/brand-new"))
    }

    @Test func plainUserMessageWithoutURLAttachmentsSuppressesProactiveIntroOnCurrentPage() {
        let suite = "SafaPiProactivePlainChat." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }

        let backend = PiRpcClient(preferences: CompanionPreferences(defaults: defaults), conversations: ConversationArchive(root: folder))
        backend.disableChildLaunch = true
        defer { backend.stop() }

        let formURL = "https://httpbin.org/forms/post"
        backend.seedFixtureTranscript { transcript in
            transcript.appendLocalUserMessage(displayText: "帮我填一下这个联系表单")
        }

        #expect(backend.hasActiveUserConversation)
        #expect(backend.shouldSuppressProactiveIntro(forURL: formURL))
        #expect(!backend.shouldSuppressProactiveIntro(forURL: formURL, allowReloadRefresh: true))
    }

    @Test func pageReloadDetectsNewDocumentIdAndUnlocksFreshSummary() async {
        let suite = "SafaPiReloadUX." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let bridge = ProactiveUXBridge()
        let companion = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )
        companion.globalObservation = true
        companion.proactiveEnabled = true
        var reloadCallbacks = 0
        companion.onPageReloaded = { reloadCallbacks += 1 }

        let article = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Example Article",
            url: "https://example.org/live",
            host: "example.org",
            isActive: true
        )
        await companion.prepare(article)
        #expect(companion.admitProactiveAttempt())
        #expect(!(await companion.checkForPageReload(article)))
        #expect(!companion.isPendingReloadIntro && reloadCallbacks == 0)

        bridge.documentID = "doc-reloaded"
        let reloaded = await companion.checkForPageReload(article)
        #expect(reloaded && reloadCallbacks == 1)
        #expect(companion.isPendingReloadIntro)
        #expect(companion.admitProactiveAttempt())

        companion.consumeReloadRefresh(documentID: "doc-reloaded")
        #expect(!companion.isPendingReloadIntro)
    }

    @Test func subtitlePrefetchServesInstantClipboardFormatsAndAIChaptersTrackSeek() async throws {
        let suite = "SafaPiChaptersUX." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let bridge = ProactiveUXBridge()
        bridge.playing = true
        bridge.nativeChapters = []
        bridge.customCues = (0..<8).map { idx in
            [
                "start": Double(idx * 30),
                "end": Double(idx * 30 + 18),
                "text": "Segment \(idx) covers key concepts around timestamp \(idx * 30)."
            ]
        }
        let companion = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )
        var chapterCallbacks = 0
        companion.onVideoChaptersNeeded = { chapterCallbacks += 1 }

        let bili = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Long Lecture",
            url: "https://www.bilibili.com/video/BV1xx411c7mD",
            host: "www.bilibili.com",
            isActive: true
        )

        await companion.prepare(bili)
        await companion.ensureSubtitlesCachedIfNeeded()
        let exportsAfterPrefetch = bridge.exportCalls
        #expect(exportsAfterPrefetch == 1)
        #expect(companion.cachedSubtitles?.cues.count == 8)
        #expect(chapterCallbacks >= 1)

        // Synchronous formatted copy in multiple formats requires zero extra bridge calls
        let mdCopy = try #require(companion.cachedFormattedSubtitles(format: .timestampedMarkdown))
        let plainCopy = try #require(companion.cachedFormattedSubtitles(format: .plainText))
        let srtCopy = try #require(companion.cachedFormattedSubtitles(format: .srt))
        #expect(mdCopy.cueCount == 8)
        #expect(plainCopy.text.contains("Segment 0"))
        #expect(srtCopy.text.contains("00:00:30,000"))
        #expect(bridge.exportCalls == exportsAfterPrefetch)

        let ctx = try #require(companion.videoChaptersContext())
        #expect((ctx["transcriptDigest"] as? String)?.contains("[0:00]") == true)

        let applied = companion.applyAIVideoChapters([
            ["id": "c0", "start": 0.0, "end": 90.0, "title": "问题引入", "summary": "定义核心目标"],
            ["id": "c1", "start": 90.0, "end": 240.0, "title": "方法拆解", "summary": "对比不同做法的取舍"]
        ], documentID: "doc-1", scope: "standalone")
        #expect(applied)
        #expect(companion.videoChapters.count == 2)
        #expect(companion.activeVideoChapter?.title == "问题引入")

        let seeked = await companion.seekVideo(to: 110.0)
        #expect(seeked && bridge.lastSeekSeconds == 110.0)

        let chatContext = try #require(companion.videoTranscriptContext(for: bili.url))
        #expect(chatContext.contains("方法拆解"))
        #expect(chatContext.contains("transcriptDigest"))
    }

    @Test func preloadedVideoCacheHydratesAcrossResetAndInvalidatesOnRetry() async throws {
        let suite = "SafaPiVideoCacheUX." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }

        let bridge = ProactiveUXBridge()
        bridge.playing = true
        bridge.nativeChapters = []
        bridge.customCues = (0..<8).map { idx in
            [
                "start": Double(idx * 30),
                "end": Double(idx * 30 + 18),
                "text": "Segment \(idx) explanation around \(idx * 30)."
            ]
        }
        let companion = ReadingCompanion(
            bridge: bridge,
            defaults: defaults,
            profileFile: root.appendingPathComponent("profile.json"),
            memoryFile: root.appendingPathComponent("memory.json")
        )

        let bili = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Preload Video",
            url: "https://www.bilibili.com/video/BV1xx411c7mD?spm_id_from=333.788",
            host: "www.bilibili.com",
            isActive: true
        )

        await companion.prepare(bili)
        await companion.ensureSubtitlesCachedIfNeeded()
        #expect(bridge.exportCalls == 1)

        let summaryText = "主线总结：\n[00:00 - 01:30] 问题引入"
        let applied = companion.applyAIVideoChapters(
            [
                ["id": "c0", "start": 0.0, "end": 90.0, "title": "问题引入", "summary": "定义核心目标"],
                ["id": "c1", "start": 90.0, "end": 240.0, "title": "方法拆解", "summary": "拆解核心方案"]
            ],
            timelineSummary: summaryText,
            model: "Gemini Flash",
            documentID: "doc-1",
            scope: "standalone"
        )
        #expect(applied)
        #expect(companion.preloadedTimelineSummary == summaryText)
        #expect(companion.preloadedTimelineSummaryModel == "Gemini Flash")

        // Reset (e.g. new session or tab switch) preserves RAM cache and restores instantaneously on canonical URL match
        companion.reset()
        #expect(companion.preloadedTimelineSummary == nil)

        let biliRevisit = TrackedTabInfo(
            id: "1:1",
            windowId: 1,
            tabIndex: 1,
            title: "Preload Video",
            url: "https://www.bilibili.com/video/BV1xx411c7mD",
            host: "www.bilibili.com",
            isActive: true
        )
        await companion.prepare(biliRevisit)
        #expect(companion.cachedSubtitles?.cues.count == 8)
        #expect(companion.videoChapters.count == 2)
        #expect(companion.preloadedTimelineSummary == summaryText)
        #expect(companion.preloadedTimelineSummaryModel == "Gemini Flash")
        #expect(bridge.exportCalls == 1)

        // Explicit retrySubtitles invalidates the cache entry for this URL
        await companion.retrySubtitles()
        #expect(companion.preloadedTimelineSummary == nil)
        #expect(companion.cachedSubtitles == nil)
    }
}
