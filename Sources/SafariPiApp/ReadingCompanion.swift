import AppKit
import Combine
import Foundation
import SafariPiCore

@MainActor protocol ReadingObservationBridge {
    func pageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any]
}
extension AppleEventsSafariBridge: ReadingObservationBridge {}

/// Current-page local preparation. No viewport/scroll tracking, model calls or search requests.
@MainActor final class ReadingCompanion: ObservableObject {
    @Published var proactiveEnabled: Bool { didSet { defaults.set(proactiveEnabled, forKey: "SafaPi.proactiveEnabled"); onPolicyChange?(); if proactiveEnabled { onSnapshotReady?() } } }
    @Published private(set) var learningProfile = LearningProfile()
    @Published private(set) var learningError: String?
    @Published private(set) var proactiveStatus = ""
    let originalCaptions = OriginalCaptionReference()
    var onOpenReference: ((URL) -> Void)?
    var onSnapshotReady: (() -> Void)?
    var onPolicyChange: (() -> Void)?
    var onAutomaticReadRequested: (() -> Void)?
    var onPerformanceResumeRequested: (() -> Void)?
    private var proactiveGate: ProactiveLearningGate
    private let profileStore: LearningProfileStore
    private var profileLoadFailed = false
    private var memoryLoadFailed = false
    @Published var allowedHosts: [String] { didSet { defaults.set(allowedHosts, forKey: "SafaPi.observationHosts"); resetForPolicyChange() } }
    @Published var globalObservation: Bool { didSet { defaults.set(globalObservation, forKey: "SafaPi.globalObservation"); resetForPolicyChange() } }
    @Published var excludedHosts: [String] { didSet { defaults.set(excludedHosts, forKey: "SafaPi.excludedHosts"); resetForPolicyChange() } }
    @Published var paused: Bool { didSet { defaults.set(paused, forKey: "SafaPi.observationPaused"); resetForPolicyChange() } }
    @Published var remembers: Bool { didSet { defaults.set(remembers, forKey: "SafaPi.remembers"); resetForPolicyChange(); if remembers { loadMemory() } } }
    @Published var videoTimelineEnabled: Bool { didSet { defaults.set(videoTimelineEnabled, forKey: "SafaPi.videoTimelineEnabled"); resetForPolicyChange() } }
    @Published var videoDanmakuEnabled: Bool {
        didSet {
            defaults.set(videoDanmakuEnabled, forKey: "SafaPi.videoDanmakuEnabled")
            if !videoDanmakuEnabled { Task { @MainActor [weak self] in await self?.clearLocalDanmaku() } }
        }
    }
    @Published var videoAIEnabled: Bool { didSet { defaults.set(videoAIEnabled, forKey: "SafaPi.videoAIEnabled"); resetForPolicyChange() } }
    @Published var pageHighlightsEnabled: Bool {
        didSet {
            defaults.set(pageHighlightsEnabled, forKey: "SafaPi.pageHighlightsEnabled")
            if !pageHighlightsEnabled { Task { @MainActor [weak self] in await self?.clearPageHighlights() } }
        }
    }
    @Published private(set) var activeHighlightsCount = 0
    @Published private(set) var aiSuggestedActions: [ChatQuickAction] = []
    @Published private(set) var videoActivated = false
    private var genericVideoPresent = false
    private var playbackDocumentID = ""
    private var playbackSource = ""
    private var playbackURL = ""
    private var playbackPlayerID = ""
    private var activationID = UUID().uuidString
    static let videoPreparationModel = "当前已选模型（精简思考）"
    var automaticAIEnabled: Bool {
        guard !blocked else { return false }
        if hasVideo { return videoActivated && videoTimelineEnabled && videoAIEnabled }
        // A paused initial detail player must not become an ordinary proactive request.
        // An inline/unplayed generic video is not a veto on independently authorized article reading.
        if let url = currentURL, VideoSite.detect(url) != nil { return false }
        return proactiveEnabled
    }
    private func videoPolicyAllows(_ url: String) -> Bool {
        safetyPauseReason == nil && videoTimelineEnabled && CompanionPrivacy.allows(url, hosts: [], global: true, excludedHosts: excludedHosts, paused: paused)
    }
    func allowsVideoPreparation(_ url: String) -> Bool {
        videoActivated && videoPolicyAllows(url) && (VideoSite.permitsDefaultProbe(url) || allows(url))
    }
    private func allowsPreparation(_ url: String) -> Bool { allows(url) || allowsVideoPreparation(url) }
    @Published private(set) var videoTip: String?
    @Published private(set) var videoProgress = VideoCompanionState()
    @Published private(set) var videoStatus = "等待播放器和已有字幕…"
    var hasVideo: Bool { snapshot["video"] is [String: Any] }
    var videoSite: VideoSite? { currentTab.flatMap { VideoSite.detect($0.url) } ?? (hasVideo ? .generic : nil) }
    private var timelineTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var timelineFailed = false
    private var videoTipUntil = Date.distantPast
    @Published var gentleHints: Bool { didSet { defaults.set(gentleHints, forKey: "SafaPi.gentleHints"); if !gentleHints { hint = nil } } }
    @Published private(set) var status = "就绪"
    @Published private(set) var snapshot: [String: Any] = [:]
    @Published private(set) var hint: String?
    @Published private(set) var memoryCount = 0
    @Published private(set) var safetyPauseReason: String?
    @Published private(set) var sampleCount = 0
    @Published private(set) var revisionChecks = 0
    @Published private(set) var lastPreparationMs = 0
    private let defaults: UserDefaults
    private let bridge: any ReadingObservationBridge
    @Published private(set) var preparing = false
    private var preparationGeneration: Int?
    var preparingCurrentDocument: Bool { preparing && preparationGeneration == generation }
    private(set) var scopeID = "standalone"
    func setScope(_ id: String) { if scopeID != id { scopeID = id; reset() } }
    private var store: CompanionMemoryStore
    private var generation = 0
    private var blocked = false
    @Published private(set) var readingFailure: String?
    @Published private(set) var waitingForPage = false
    @Published private(set) var isLiveUpdatingPage = false
    private var settling = PageSettlingBudget()
    var preparationFollowupDelay: TimeInterval? { waitingForPage ? settling.delay() : nil }
    func applyAISuggestedActions(_ raw: [[String: Any]], documentID: String, scope: String) {
        guard scope == scopeID, snapshot["documentId"] as? String == documentID else { return }
        let parsed = PageIntentSuggestions.parseAISuggestions(raw)
        if !parsed.isEmpty {
            aiSuggestedActions = parsed
        }
    }

    func resetProactiveAttemptForCurrentPage() {
        if let tab = currentTab, let key = ProactiveLearningGate.pageKey(scope: scopeID, url: tab.url) {
            proactiveGate.forget(key: key)
        }
        proactiveStatus = ""
    }

    func retryCurrentPage() {
        if let tab = currentTab, let key = ProactiveLearningGate.pageKey(scope: scopeID, url: tab.url) {
            proactiveGate.forget(key: key)
        }
        if safetyPauseReason != nil {
            onPerformanceResumeRequested?()
            safetyPauseReason = nil
        }
        resetForPolicyChange()
    }
    func noteNavigationTransition(canFollowUp: Bool = true) { reset(); waitingForPage = true; if canFollowUp { settling.wait() } }
    func stopForMetadataError(_ error: SafariContextError) {
        let target = currentTab
        reset(); currentTab = target // Keep the failed target stamp: cached readiness must not reset its hard-error latch.
        blocked = true; readingFailure = error.localizedDescription
    }
    private var currentTab: TrackedTabInfo?
    var currentURL: String? { currentTab?.url }
    var currentPageTabID: String? { currentTab?.id }
    private var checked = Date.distantPast
    private var preparedAt = Date.distantPast
    private var recorded = Date.distantPast
    private var gate = CompanionNudgeGate()
    private(set) var revisions = PageRevisionMemory()
    func friendlyStatus(url: String) -> String {
        if paused { return "已暂停自动读取。" }
        if let reason = safetyPauseReason {
            return reason == "memory_budget" ? "内存占用偏高，已保护性暂停自动读取。" : "资源占用偏高，已保护性暂停自动读取。"
        }
        if url.isEmpty || url == "about:blank" || url.hasPrefix("favorites:") || url.hasPrefix("safari:") { return "未打开网页。" }
        if blocked, currentTab?.url == url { return readingFailure ?? "这页暂时无法读取。" }
        if !allowsPreparation(url) {
            if SafariBrowserPolicy.publicWebURL(url) == nil { return "本地或非公开页面不自动读取。" }
            if CompanionPrivacy.canonicalURL(url) == nil { return "隐私保护：登录、邮件或含凭证页面不自动读取。" }
            if let host = URL(string: url)?.host?.lowercased(),
               excludedHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                return "此网站已设为不自动读取。"
            }
            return "自动读取未开启（可在设置开启）。"
        }
        if preparingCurrentDocument, currentTab?.url == url { return "正在提取页面内容…" }
        if waitingForPage { return preparationFollowupDelay == nil ? "页面仍在更新，可点重新读取。" : "正在等页面加载稳定…" }
        if snapshot["url"] as? String != url { return "等待读取这页。" }
        if (snapshot["blocks"] as? [[String: Any]] ?? []).isEmpty { return hasVideo ? "已识别播放器，正文不可提取。" : "没有可提取的正文。" }
        if isLiveUpdatingPage {
            return snapshot["truncated"] as? Bool == true
                ? "页面持续更新中，已先读取目前部分内容。"
                : "页面持续更新中，已先读取目前内容。"
        }
        if snapshot["truncated"] as? Bool == true { return "已读取部分正文。" }
        return "正文已就绪。"
    }

    init(bridge: any ReadingObservationBridge, defaults: UserDefaults = .standard, profileFile: URL? = nil, memoryFile: URL? = nil) {
        self.bridge = bridge; self.defaults = defaults
        proactiveEnabled = defaults.bool(forKey: "SafaPi.proactiveEnabled")
        proactiveGate = ProactiveLearningGate()
        defaults.removeObject(forKey: "SafaPi.proactiveAttempts")
        profileStore = LearningProfileStore(file: profileFile ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SafariPi/learning-profile.json"))
        do { learningProfile = try profileStore.load() } catch { profileLoadFailed = true; learningError = "学习资料暂时打不开，原文件已保留。" }
        allowedHosts = defaults.stringArray(forKey: "SafaPi.observationHosts") ?? []
        globalObservation = defaults.bool(forKey: "SafaPi.globalObservation")
        excludedHosts = defaults.stringArray(forKey: "SafaPi.excludedHosts") ?? []
        paused = defaults.bool(forKey: "SafaPi.observationPaused")
        remembers = defaults.bool(forKey: "SafaPi.remembers")
        videoTimelineEnabled = defaults.object(forKey: "SafaPi.videoTimelineEnabled") as? Bool ?? true
        videoDanmakuEnabled = defaults.object(forKey: "SafaPi.videoDanmakuEnabled") as? Bool ?? true
        videoAIEnabled = defaults.object(forKey: "SafaPi.videoAIEnabled") as? Bool ?? true
        pageHighlightsEnabled = defaults.object(forKey: "SafaPi.pageHighlightsEnabled") as? Bool ?? true
        if defaults.object(forKey: "SafaPi.videoTimelineEnabled") == nil { defaults.set(true, forKey: "SafaPi.videoTimelineEnabled") }
        if defaults.object(forKey: "SafaPi.videoDanmakuEnabled") == nil { defaults.set(true, forKey: "SafaPi.videoDanmakuEnabled") }
        if defaults.object(forKey: "SafaPi.videoAIEnabled") == nil { defaults.set(true, forKey: "SafaPi.videoAIEnabled") }
        if defaults.object(forKey: "SafaPi.pageHighlightsEnabled") == nil { defaults.set(true, forKey: "SafaPi.pageHighlightsEnabled") }
        gentleHints = defaults.object(forKey: "SafaPi.gentleHints") as? Bool ?? true
        store = CompanionMemoryStore(file: memoryFile ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SafariPi/companion-memory.json"))
        if remembers { loadMemory() }
    }
    func allows(_ url: String) -> Bool {
        safetyPauseReason == nil && CompanionPrivacy.allows(url, hosts: allowedHosts, global: globalObservation, excludedHosts: excludedHosts, paused: paused)
    }
    func suspendForPerformance(_ reason: String) { safetyPauseReason = reason; reset() }
    func resumeAfterPerformancePause() { safetyPauseReason = nil; resetForPolicyChange() }
    func excludeSite(_ url: String) {
        guard let host = URL(string: url)?.host?.lowercased(), !excludedHosts.contains(host) else { return }
        excludedHosts.append(host)
    }
    private func relatedMemory(_ url: String) -> [CompanionMemoryEntry] {
        store.related(to: url, hosts: allowedHosts, global: globalObservation, excludedHosts: excludedHosts, scopeID: scopeID)
    }
    func enableSite(_ url: String) {
        guard CompanionPrivacy.canonicalURL(url) != nil, let host = URL(string: url)?.host?.lowercased(), !allowedHosts.contains(host) else { return }
        allowedHosts.append(host)
    }
    func removeSite(_ host: String) { allowedHosts.removeAll { $0 == host } }
    private func resetForPolicyChange() { reset(); onAutomaticReadRequested?() }
    func reset() {
        onPolicyChange?()
        originalCaptions.cancel()
        timelineTask?.cancel(); timelineTask = nil; timelineFailed = false; videoTip = nil
        videoActivated = false; genericVideoPresent = false; playbackDocumentID = ""; playbackSource = ""; playbackURL = ""; playbackPlayerID = ""; activationID = UUID().uuidString
        videoProgress = .init(); videoStatus = "等待播放器和已有字幕…"; proactiveStatus = ""; activeHighlightsCount = 0; aiSuggestedActions = []
        if let tab = currentTab {
            let previous = cleanupTask, bridge = self.bridge
            cleanupTask = Task { @MainActor in
                await previous?.value
                _ = try? await bridge.pageOperation(tab: tab, request: ["operation": "reading_cancel"])
                _ = try? await bridge.pageOperation(tab: tab, request: ["operation": "caption_cancel"])
            }
        }
        currentTab = nil; generation += 1; blocked = false; readingFailure = nil; waitingForPage = false; isLiveUpdatingPage = false; settling = .init(); snapshot = [:]; hint = nil; checked = .distantPast; preparedAt = .distantPast
        status = paused ? "已暂停自动读取。" : "等待读取这页。"
    }
    func refreshMemoryForInspection() { loadMemory() }
    private func loadMemory() {
        do { try store.load(); memoryCount = store.entries.count; memoryLoadFailed = false }
        catch { memoryLoadFailed = true; learningError = "阅读记忆暂时打不开，原文件已保留，已暂停写入。" }
    }
    func forgetMemory() {
        do { try store.forget(); revisions.clear(); memoryCount = 0; hint = nil; memoryLoadFailed = false; learningError = nil }
        catch { learningError = "阅读记忆没有清除成功，原文件已保留。" }
    }

    func prepare(_ tab: TrackedTabInfo?, force: Bool = false, now: Date = Date(), mayContinue: @escaping @MainActor () -> Bool = { true }) async {
        guard let tab else { if currentTab != nil { reset() }; return }
        let sameTarget = currentTab?.id == tab.id && currentTab?.url == tab.url
        let canProbe = videoPolicyAllows(tab.url) && (VideoSite.permitsDefaultProbe(tab.url) || (sameTarget && allows(tab.url) && genericVideoPresent && !VideoSite.isFeed(tab.url) && !VideoSite.isSearchResults(tab.url)))
        guard allows(tab.url) || canProbe else { if currentTab != nil { reset() }; return }
        guard mayContinue() else { return }
        if currentTab?.id != tab.id || currentTab?.url != tab.url { reset(); currentTab = tab }
        let queuedGeneration = generation
        await cleanupTask?.value
        guard queuedGeneration == generation, !Task.isCancelled, mayContinue(), !blocked || force else { return }
        if preparing {
            if preparationGeneration != generation { waitingForPage = true; settling.wait(now: now) }
            return
        }
        if waitingForPage, !force {
            guard let next = settling.delay(now: now), next <= 0 else { return }
        }
        if canProbe {
            guard let playback = await classifiedPageRead(tab: tab, request: ["operation": "playback_status", "allowGeneric": allows(tab.url)], now: now) else { return }
            guard queuedGeneration == generation, !Task.isCancelled, mayContinue(), videoPolicyAllows(tab.url), CompanionPrivacy.sameDocumentURL(playback["url"] as? String ?? "", tab.url) else { return }
            let doc = playback["documentId"] as? String ?? "", source = playback["source"] as? String ?? "", playerID = playback["playerID"] as? String ?? ""
            if !playbackDocumentID.isEmpty && (doc != playbackDocumentID || source != playbackSource || playerID != playbackPlayerID) {
                reset(); currentTab = tab
                return // Retire old source; the next bounded probe may activate the new one.
            }
            playbackDocumentID = doc; playbackSource = source; playbackURL = playback["url"] as? String ?? ""; playbackPlayerID = playerID
            if playback["playing"] as? Bool == true, !doc.isEmpty, !source.isEmpty, !playerID.isEmpty, !videoActivated {
                videoActivated = true; snapshot = [:]; checked = .distantPast
            }
        }
        guard allowsPreparation(tab.url) else { return }
        if snapshot["video"] is [String: Any] { startTimeline(tab, mayContinue: mayContinue) }
        // Stable pages retain a single bounded current-document cache. Scrolling does nothing.
        guard force || snapshot.isEmpty || now.timeIntervalSince(checked) >= 30 else { onSnapshotReady?(); return }
        preparing = true; preparationGeneration = generation
        defer { preparing = false; preparationGeneration = nil; status = friendlyStatus(url: currentTab?.url ?? "") }
        checked = now; let expected = generation
        let started = Date()
        do {
            if !snapshot.isEmpty {
                // A public PDF is a bounded URL-download snapshot, not a mutable DOM observer.
                if snapshot["kind"] as? String == "pdf", !force { return }
                revisionChecks += 1
                let state = try await videoPageOperation(tab: tab, request: ["operation": "reading_status"])
                guard expected == generation, allowsPreparation(tab.url), mayContinue(), CompanionPrivacy.sameDocumentURL(state["url"] as? String ?? "", tab.url) else { return }
                let same = state["documentId"] as? String == snapshot["documentId"] as? String && state["preparationId"] as? String == snapshot["preparationId"] as? String && state["revision"] as? Int == snapshot["revision"] as? Int
                if same && !force { return }
                if !force && ((state["quietMs"] as? Double ?? 0) < 1000 || now.timeIntervalSince(preparedAt) < 30) { return }
            }
            sampleCount += 1
            var value = try await videoPageOperation(tab: tab, request: ["operation": "prepare_reading", "refreshEmpty": waitingForPage])
            guard expected == generation, !Task.isCancelled, allowsPreparation(tab.url), mayContinue() else { return }
            guard CompanionPrivacy.sameDocumentURL(value["url"] as? String ?? "", tab.url) else { throw SafariContextError.pageTransition }
            let rawBlocks = value["blocks"] as? [[String: Any]] ?? []
            let isLoading = value["readyState"] as? String == "loading"
            let isQuiet = (value["quietMs"] as? Double ?? 2000) >= 1000
            let hasReadableContent = rawBlocks.contains { !($0["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                || value["video"] is [String: Any]
            // Browser completion can be held open by unrelated resources. Give readable
            // content one short settle chance, but never turn an absent document into evidence.
            if value["status"] as? String == "waiting" || (isLoading && !hasReadableContent) {
                waitingForPage = true; isLiveUpdatingPage = false; snapshot = [:]; settling.wait(now: now); return
            }
            let needsSettle = isLoading || !isQuiet
            if needsSettle {
                if !hasReadableContent || (!force && snapshot.isEmpty && settling.checks == 0) {
                    waitingForPage = true; isLiveUpdatingPage = false; snapshot = [:]; settling.wait(now: now); return
                }
            }
            let liveUpdating = needsSettle && hasReadableContent
            if videoActivated, value["documentId"] as? String != playbackDocumentID { reset(); return }
            if !hasReadableContent, settling.checks == 0 {
                waitingForPage = true; isLiveUpdatingPage = false; snapshot = [:]; settling.wait(now: now); return
            }
            value["observedDocumentURL"] = value["url"]; value["url"] = tab.url
            if liveUpdating { value["liveUpdating"] = true }
            genericVideoPresent = value["video"] is [String: Any] && !VideoSite.isFeed(tab.url) && !VideoSite.isSearchResults(tab.url)
            if !videoActivated { value["video"] = nil }
            if videoActivated, value["video"] is [String: Any] {
                videoStatus = "正在查找已有字幕与章节…"
                let captions = try await videoPageOperation(tab: tab, request: ["operation": "caption_start"])
                guard expected == generation, allowsPreparation(tab.url), mayContinue(), CompanionPrivacy.sameDocumentURL(captions["url"] as? String ?? "", tab.url) else { return }
                value["captions"] = captions
            }
            snapshot = value; preparedAt = now; blocked = false; readingFailure = nil
            waitingForPage = false; isLiveUpdatingPage = liveUpdating; settling.clearPending()
            if value["video"] is [String: Any] {
                videoStatus = videoTimelineEnabled ? "正在准备视频提示…" : "视频进度提示已关闭。"
                startTimeline(tab, mayContinue: mayContinue)
            }
            lastPreparationMs = Int(Date().timeIntervalSince(started) * 1000)
            let blocks = value["blocks"] as? [[String: Any]] ?? []
            let note = revisions.record(url: tab.url, blocks: blocks.compactMap { $0["text"] as? String }, now: now, scopeID: scopeID)
            status = friendlyStatus(url: tab.url)
            if remembers, !memoryLoadFailed, allows(tab.url) {
                do {
                    if let note { try store.record(url: tab.url, title: tab.title, text: "旧版本：\n\(String(note.previous.prefix(900)))\n更新后：\n\(String(note.current.prefix(900)))", kind: "revision", now: now, scopeID: scopeID) }
                    if Date().timeIntervalSince(recorded) >= 60 {
                        let text = blocks.compactMap { $0["text"] as? String }.prefix(5).joined(separator: "\n")
                        try store.record(url: tab.url, title: tab.title, text: text, kind: "reading", scopeID: scopeID); recorded = Date()
                    }
                    memoryCount = store.entries.count
                } catch { memoryLoadFailed = true; learningError = "阅读记忆暂时无法保存，已暂停写入。网页预读仍可继续。" }
            }
            hint = nil
            onSnapshotReady?() // An opening never waits for a complete subtitle/timeline plan.
        } catch {
            if expected == generation, !Task.isCancelled {
                snapshot = [:]
                if error as? SafariContextError == .pageTransition {
                    waitingForPage = true; settling.wait(now: now); blocked = false; readingFailure = nil
                } else {
                    blocked = true; waitingForPage = false; settling.clearPending()
                    readingFailure = error.localizedDescription; status = "预读已停止：\(error.localizedDescription)"
                }
            }
        }
    }
    private func videoPageOperation(tab: TrackedTabInfo, request: [String: Any]) async throws -> [String: Any] {
        var request = request
        if videoActivated {
            request["expectedPlayback"] = ["url": playbackURL, "documentId": playbackDocumentID, "source": playbackSource, "playerID": playbackPlayerID]
            request["allowGeneric"] = allows(tab.url)
        }
        return try await bridge.pageOperation(tab: tab, request: request)
    }
    private func startTimeline(_ tab: TrackedTabInfo, mayContinue: @escaping @MainActor () -> Bool) {
        guard videoActivated, videoTimelineEnabled, timelineTask == nil, !timelineFailed else { return }
        let expected = generation
        timelineTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == expected { self.timelineTask = nil } }
            do {
                guard expected == self.generation, !Task.isCancelled, self.allowsPreparation(tab.url), self.videoTimelineEnabled, mayContinue() else { return }
                let started = try await self.videoPageOperation(tab: tab, request: ["operation": "timeline_start", "danmakuEnabled": self.videoDanmakuEnabled])
                guard expected == self.generation, !Task.isCancelled else { return }
                let retiredDocument = started["documentId"] as? String ?? "", retiredPlan = started["planId"] as? String ?? ""
                var delay: Double = 2
                let preparationDeadline = Date().addingTimeInterval(18)
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(delay))
                    guard expected == self.generation, self.allowsPreparation(tab.url), self.videoTimelineEnabled, mayContinue() else {
                        if expected == self.generation {
                            _ = try? await self.bridge.pageOperation(tab: tab, request: ["operation": "timeline_suspend", "documentId": retiredDocument, "planId": retiredPlan])
                        }
                        return
                    }
                    let result = try await self.videoPageOperation(tab: tab, request: ["operation": "timeline_poll", "danmakuEnabled": self.videoDanmakuEnabled])
                    guard expected == self.generation, !Task.isCancelled, self.allowsPreparation(tab.url), CompanionPrivacy.sameDocumentURL(result["url"] as? String ?? "", tab.url) else { return }
                    let status = result["status"] as? String
                    if status == "stale" { self.reset(); return }
                    if status == "loading", Date() >= preparationDeadline {
                        self.timelineFailed = true; self.videoStatus = "字幕时间轴加载超时，仍可直接提问。"
                        _ = try? await self.bridge.pageOperation(tab: tab, request: ["operation": "timeline_suspend", "documentId": retiredDocument, "planId": retiredPlan])
                        self.considerOriginalCaptions(tab); self.onSnapshotReady?(); return
                    }
                    if status == "unavailable" {
                        self.timelineFailed = true; self.videoStatus = "未检测到可用字幕或章节，仅支持常规提问。"
                        self.considerOriginalCaptions(tab); self.onSnapshotReady?(); return
                    }
                    delay = result["paused"] as? Bool == true ? 8 : 2
                    if status == "ready", self.snapshot["timelinePlan"] == nil {
                        let plan = try await self.videoPageOperation(tab: tab, request: ["operation": "timeline_plan"])
                        guard expected == self.generation, !Task.isCancelled else { return }
                        guard CompanionPrivacy.sameDocumentURL(plan["url"] as? String ?? "", tab.url), self.allowsPreparation(tab.url), mayContinue() else { return }
                        self.snapshot["timelinePlan"] = plan
                        self.configureVideoPlan(plan)
                        self.videoStatus = "已准备 \(self.videoProgress.points.count) 个提示，到达后展开，回退时保留。"
                        self.onSnapshotReady?()
                    }
                    self.ingestVideoProgress(result)
                }
            } catch { if expected == self.generation && !Task.isCancelled {
                self.timelineFailed = true; self.videoStatus = "视频提示暂不可用，本次不会自动重试。"; self.considerOriginalCaptions(tab); self.onSnapshotReady?()
            } }
        }
    }
    private func considerOriginalCaptions(_ tab: TrackedTabInfo) {
        guard videoActivated, VideoSite.detect(tab.url) == .bilibili else { return }
        let expected = generation
        originalCaptions.consider(key: scopeID + "\n" + activationID, url: tab.url, title: tab.title,
                                  metadata: snapshot["videoLearningMetadata"] as? [String: Any] ?? [:]) { [weak self] in
            guard let self, self.generation == expected else { return false }
            return await self.validateActivatedVideo(tab)
        }
    }
    private func validateActivatedVideo(_ tab: TrackedTabInfo) async -> Bool {
        guard currentURL == tab.url, allowsVideoPreparation(tab.url),
              let playback = try? await bridge.pageOperation(tab: tab, request: ["operation": "playback_status", "allowGeneric": allows(tab.url)]) else { return false }
        return currentURL == tab.url && allowsVideoPreparation(tab.url) && playback["documentId"] as? String == playbackDocumentID &&
            playback["source"] as? String == playbackSource && playback["playerID"] as? String == playbackPlayerID && CompanionPrivacy.sameDocumentURL(playback["url"] as? String ?? "", tab.url)
    }
    func analysisSourceBinding(documentID: String?) async -> [String: Any]? {
        guard let tab = currentTab, let doc = snapshot["documentId"] as? String else { return documentID == nil ? [:] : nil }
        guard documentID == nil || documentID == doc, allowsPreparation(tab.url) else { return nil }
        var binding: [String: Any] = ["documentId": doc, "url": tab.url, "preparationId": snapshot["preparationId"] ?? "",
                                      "revision": snapshot["revision"] ?? 0, "kind": snapshot["kind"] ?? "web"]
        if hasVideo { binding["videoActivation"] = activationID }
        return await validateAnalysisSource(binding) ? binding : nil
    }
    func validateAnalysisSource(_ binding: [String: Any]) async -> Bool {
        if binding.isEmpty { return true } // Explicit chat-only evidence, fenced separately to manual turn/session.
        guard let tab = currentTab, binding["url"] as? String == tab.url, allowsPreparation(tab.url),
              binding["documentId"] as? String == snapshot["documentId"] as? String else { return false }
        let expected = generation
        if binding["videoActivation"] != nil {
            guard binding["videoActivation"] as? String == activationID, await validateActivatedVideo(tab), expected == generation else { return false }
        }
        if binding["kind"] as? String == "pdf" {
            let result = try? await bridge.pageOperation(tab: tab, request: ["operation": "pdf_target_status"])
            return expected == generation && currentURL == tab.url && allowsPreparation(tab.url) && result?["verified"] as? Bool == true && binding["documentId"] as? String == snapshot["documentId"] as? String
        }
        guard let result = try? await videoPageOperation(tab: tab, request: ["operation": "reading_status"]) else { return false }
        return expected == generation && currentURL == tab.url && allowsPreparation(tab.url) && binding["documentId"] as? String == result["documentId"] as? String &&
            binding["preparationId"] as? String == result["preparationId"] as? String && binding["revision"] as? Int == result["revision"] as? Int
    }
    func originalReferenceContext(for url: String) async -> [String: Any]? {
        guard let tab = currentTab, tab.url == url, await validateActivatedVideo(tab) else { return nil }
        return originalCaptions.context(for: url)
    }
    func applyPageHighlights(documentID: String, items: [[String: String]], scope: String) async throws -> Int {
        guard scope == scopeID, pageHighlightsEnabled, !hasVideo,
              snapshot["kind"] as? String != "pdf",
              snapshot["documentId"] as? String == documentID,
              let tab = currentTab, allows(tab.url), !items.isEmpty, items.count <= 8 else { return 0 }
        let expected = generation
        let siteLabel = WebsiteCategory.detect(url: tab.url, pageKind: snapshot["kind"] as? String, hasVideo: false).displayName
        let result = try await bridge.pageOperation(tab: tab, request: [
            "operation": "highlights_set",
            "url": tab.url,
            "documentId": documentID,
            "items": items,
            "siteLabel": siteLabel
        ])
        guard generation == expected, scope == scopeID, allows(tab.url),
              result["documentId"] as? String == documentID else { return 0 }
        let applied = result["applied"] as? Int ?? 0
        activeHighlightsCount = applied
        return applied
    }
    func clearPageHighlights() async {
        activeHighlightsCount = 0
        guard let tab = currentTab else { return }
        _ = try? await bridge.pageOperation(tab: tab, request: ["operation": "highlights_clear"])
    }
    func sendLocalDanmaku(text: String, style: String = "insight", mode: String = "scroll") async -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, videoActivated, let tab = currentTab, allowsVideoPreparation(tab.url),
              let doc = snapshot["documentId"] as? String, !doc.isEmpty else { return false }
        let bounded = String(clean.prefix(60))
        let result = try? await videoPageOperation(tab: tab, request: [
            "operation": "danmaku_send",
            "url": tab.url,
            "documentId": doc,
            "items": [["text": bounded, "style": style, "mode": mode]]
        ])
        return (result?["sent"] as? Int ?? 0) > 0
    }
    func clearLocalDanmaku() async {
        guard let tab = currentTab else { return }
        _ = try? await bridge.pageOperation(tab: tab, request: ["operation": "danmaku_clear"])
    }
    func applyVideoPrompts(planID: String, documentID: String, entries: [[String: String]], scope: String) async throws -> Bool {
        guard scope == scopeID, snapshot["documentId"] as? String == documentID, videoTimelineEnabled, let tab = currentTab, allowsPreparation(tab.url), entries.count <= 24 else { return false }
        let expected = generation
        let result = try await videoPageOperation(tab: tab, request: ["operation": "timeline_set", "planId": planID, "documentId": documentID, "entries": entries, "danmakuEnabled": videoDanmakuEnabled])
        guard generation == expected, scope == scopeID, allowsPreparation(tab.url), result["documentId"] as? String == documentID,
              result["planId"] as? String == planID, result["updated"] as? Int == entries.count else { return false }
        snapshot["timelinePlan"] = result
        configureVideoPlan(result)
        ingestVideoProgress(result)
        return true
    }
    private func configureVideoPlan(_ plan: [String: Any]) {
        guard let doc = plan["documentId"] as? String, let id = plan["planId"] as? String,
              doc == snapshot["documentId"] as? String,
              let entries = plan["entries"] as? [[String: Any]], entries.count <= 24 else { return }
        let points = entries.compactMap { row -> VideoCompanionState.Point? in
            guard let id = row["id"] as? String, let start = row["start"] as? Double,
                  let end = row["end"] as? Double, let revealAt = row["revealAt"] as? Double else { return nil }
            return .init(id: id, start: start, end: end, revealAt: revealAt)
        }
        guard points.count == entries.count else { return }
        _ = videoProgress.configure(documentID: doc, planID: id, points: points)
    }
    private func ingestVideoProgress(_ data: [String: Any]) {
        guard let doc = data["documentId"] as? String, doc == snapshot["documentId"] as? String,
              let id = data["planId"] as? String, id == videoProgress.planID,
              let time = data["currentTime"] as? Double else { return }
        videoProgress.progress(documentID: doc, planID: id, time: time, duration: data["duration"] as? Double, paused: data["paused"] as? Bool ?? true)
        for row in (data["revealed"] as? [[String: Any]] ?? []).prefix(24) {
            guard let cue = row["id"] as? String, let at = row["reachedAt"] as? Double,
                  let message = row["message"] as? String else { continue }
            _ = videoProgress.reveal(documentID: doc, planID: id, id: cue, reachedAt: at, message: message, source: row["source"] as? String ?? "")
        }
        if let latest = videoProgress.mostRecentMoment {
            videoTip = VideoCompanionState.timestamp(latest.start) + " " + latest.message
            videoTipUntil = .distantFuture
        }
    }
    var memoryEntries: [CompanionMemoryEntry] { store.entries }
    func editMemory(id: UUID, text: String) { guard !memoryLoadFailed else { return }; do { try store.update(id: id, text: text); memoryCount = store.entries.count; learningError = nil } catch { learningError = "这条记忆没有保存成功。" } }
    func deleteMemory(id: UUID) { guard !memoryLoadFailed else { return }; do { try store.remove(id: id); memoryCount = store.entries.count; learningError = nil } catch { learningError = "这条记忆没有删除成功。" } }
    func saveLearningProfile(goals: String, interests: String) {
        guard !profileLoadFailed else { learningError = "学习资料暂时打不开，原文件已保留。请先检查或清空资料。"; return }
        do { let value = LearningProfile(goals: goals, interests: interests); try profileStore.save(value); learningProfile = value; learningError = nil; onPolicyChange?() }
        catch { learningError = "学习资料没有保存成功，请缩短内容或检查本机存储。" }
    }
    func clearLearningProfile() {
        do { try profileStore.clear(); learningProfile = .init(); profileLoadFailed = false; learningError = nil; onPolicyChange?() }
        catch { learningError = "学习资料没有清除成功。" }
    }
    var mayPrepareProactiveIntro: Bool {
        guard automaticAIEnabled, let tab = currentTab, let key = ProactiveLearningGate.pageKey(scope: scopeID, url: tab.url) else { return false }
        return proactiveGate.canAdmit(key: key)
    }
    func admitProactiveAttempt() -> Bool {
        guard automaticAIEnabled, let tab = currentTab, allowsPreparation(tab.url), snapshot["url"] as? String == tab.url,
              let key = ProactiveLearningGate.pageKey(scope: scopeID, url: tab.url) else { return false }
        return proactiveGate.admit(key: key)
    }
    func proactiveContext() -> [String: Any]? {
        guard automaticAIEnabled, let tab = currentTab, allowsPreparation(tab.url), snapshot["url"] as? String == tab.url,
              let doc = snapshot["documentId"] as? String else { return nil }
        let blocks = snapshot["blocks"] as? [[String: Any]] ?? []
        var pieces: [String] = []
        let stride = max(1, blocks.count / 8)
        for i in Swift.stride(from: 0, to: blocks.count, by: stride).prefix(8) { pieces.append(String((blocks[i]["text"] as? String ?? "").prefix(375))) }
        let pageKind = snapshot["kind"] as? String ?? "web"
        let siteType = WebsiteCategory.detect(url: tab.url, pageKind: pageKind, hasVideo: hasVideo)
        var context: [String: Any] = ["scope": scopeID, "url": tab.url, "tabId": tab.id, "documentId": doc,
            "preparationId": snapshot["preparationId"] ?? "", "revision": snapshot["revision"] ?? 0,
            "liveUpdating": isLiveUpdatingPage,
            "siteType": siteType.rawValue, "pageKind": pageKind,
            "title": String(tab.title.prefix(240)), "outline": Array((snapshot["outline"] as? [String] ?? []).prefix(6)).map { String($0.prefix(120)) },
            "excerpts": pieces, "truncated": snapshot["truncated"] ?? false,
            "profile": ["goals": String(learningProfile.goals.prefix(1000)), "interests": String(learningProfile.interests.prefix(1000)), "truncated": learningProfile.goals.count > 1000 || learningProfile.interests.count > 1000]]
        if !hasVideo, pageKind != "pdf", pageHighlightsEnabled {
            var candidates: [[String: String]] = []
            for i in Swift.stride(from: 0, to: blocks.count, by: stride).prefix(8) {
                guard let eid = blocks[i]["elementId"] as? String, !eid.isEmpty,
                      let rawText = blocks[i]["text"] as? String else { continue }
                let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= 12 {
                    candidates.append(["elementId": eid, "text": String(trimmed.prefix(280))])
                }
            }
            if !candidates.isEmpty { context["highlightCandidates"] = candidates }
        }
        if hasVideo {
            // The default video grant is not a grant to upload ordinary webpage prose or a profile.
            context.removeValue(forKey: "excerpts"); context.removeValue(forKey: "outline"); context.removeValue(forKey: "profile"); context.removeValue(forKey: "highlightCandidates")
            context["preparationKind"] = "video"
            context["videoActivation"] = activationID
            context["video"] = ["currentTime": videoProgress.currentTime, "introEvidence": Array(videoProgress.moments.map { String($0.message.prefix(240)) }.suffix(3)),
                                "learningMetadata": snapshot["videoLearningMetadata"] as? [String: Any] ?? [:]]
        }
        // Only source-aligned timeline evidence belongs here. Future reference subtitles must
        // remain separate from these timed entries and cannot supply reveal points.
        if let plan = snapshot["timelinePlan"] as? [String: Any], let entries = plan["entries"] as? [[String: Any]], !entries.isEmpty {
            let selected = entries.count <= 8 ? entries : (0..<8).map { entries[$0 * (entries.count - 1) / 7] }
            context["videoPlan"] = ["planId": plan["planId"] ?? "", "documentId": doc, "entries": selected.map { ["id": $0["id"] ?? "", "start": $0["start"] ?? 0, "end": $0["end"] ?? 0, "evidence": $0["evidence"] ?? ""] }, "coverageTruncated": plan["coverageTruncated"] ?? false]
        }
        guard hasVideo ? !tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : pieces.joined().count >= 80 else { return nil }
        return context
    }
    private func classifiedPageRead(tab: TrackedTabInfo, request: [String: Any], now: Date = Date()) async -> [String: Any]? {
        let expected = generation
        guard !blocked else { return nil }
        do {
            let value = try await videoPageOperation(tab: tab, request: request)
            guard expected == generation, !Task.isCancelled, currentTab?.id == tab.id, currentTab?.url == tab.url else { return nil }
            return value
        } catch {
            guard expected == generation, !Task.isCancelled else { return nil }
            if error as? SafariContextError == .pageTransition {
                let consumed = settling, target = currentTab
                reset(); currentTab = target; settling = consumed; waitingForPage = true; settling.wait(now: now)
            } else {
                stopForMetadataError(error as? SafariContextError ?? .executionFailed(error.localizedDescription))
            }
            return nil
        }
    }
    func validateProactiveContext(_ frozen: [String: Any], allowRootReplacement: Bool = false) async -> Bool {
        guard !snapshot.isEmpty, automaticAIEnabled, let tab = currentTab, allowsPreparation(tab.url),
              frozen["scope"] as? String == scopeID,
              CompanionPrivacy.sameDocumentURL(frozen["url"] as? String ?? "", tab.url),
              frozen["tabId"] as? String == tab.id else { return false }
        if hasVideo {
            guard frozen["videoActivation"] as? String == activationID else { return false }
            guard let playback = await classifiedPageRead(tab: tab, request: ["operation": "playback_status", "allowGeneric": allows(tab.url)]),
                  playback["documentId"] as? String == playbackDocumentID, playback["source"] as? String == playbackSource, playback["playerID"] as? String == playbackPlayerID,
                  CompanionPrivacy.sameDocumentURL(playback["url"] as? String ?? "", tab.url), automaticAIEnabled, allowsVideoPreparation(tab.url) else { return false }
        }
        if snapshot["kind"] as? String == "pdf" {
            let verification = await classifiedPageRead(tab: tab, request: ["operation": "pdf_target_status"])
            return verification?["verified"] as? Bool == true && automaticAIEnabled && allowsPreparation(tab.url) &&
                frozen["scope"] as? String == scopeID && frozen["documentId"] as? String == snapshot["documentId"] as? String &&
                frozen["preparationId"] as? String == snapshot["preparationId"] as? String
        }
        guard let latest = await classifiedPageRead(tab: tab, request: ["operation": "reading_status"]) else { return false }
        let rootMatches = allowRootReplacement || (frozen["preparationId"] as? String == latest["preparationId"] as? String)
        return automaticAIEnabled && allowsPreparation(tab.url) &&
            CompanionPrivacy.sameDocumentURL(latest["url"] as? String ?? "", tab.url) &&
            frozen["documentId"] as? String == latest["documentId"] as? String &&
            rootMatches
    }
    func setProactiveStatus(_ text: String) { if proactiveStatus != text { proactiveStatus = text } }
    var proactiveEligibilityStatus: String? {
        guard automaticAIEnabled, let tab = currentTab, let key = ProactiveLearningGate.pageKey(scope: scopeID, url: tab.url) else { return nil }
        switch proactiveGate.eligibility(key: key) {
        case .available: return nil
        case .alreadyAttempted: return proactiveStatus
        }
    }
    func learningContext() -> String {
        let value: [String: Any] = ["goals": String(learningProfile.goals.prefix(1000)), "interests": String(learningProfile.interests.prefix(1000))]
        let data = (try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys)) ?? Data()
        return "用户自行编辑的当前学习资料，以此版本为准；空项表示没有保留，勿沿用旧目标：" + String(decoding: data, as: UTF8.self)
    }
    func modelContext(url: String) -> String {
        guard allows(url), snapshot["url"] as? String == url else { return "" }
        let blocks = snapshot["blocks"] as? [[String: Any]] ?? []
        // A representative, bounded context, not an implicit upload of the whole local cache.
        var excerpts: [String] = []; var budget = 6000
        let stride = max(1, blocks.count / 12)
        for i in Swift.stride(from: 0, to: blocks.count, by: stride).prefix(12) {
            let text = String((blocks[i]["text"] as? String ?? "").prefix(min(500, budget))); budget -= text.count
            excerpts.append(text)
        }
        let scopeNote = isLiveUpdatingPage
            ? "该网页正在持续动态更新，以下为当前时刻抓取到的最新页面结构与抽样片段；请先向用户说明目前页面上正在呈现什么内容，必要时再按需 inspect 刷新。"
            : "本地整页结构与抽样片段；不是模型已理解全文，不代表用户正在看的位置。引用须重新 inspect 校验。"
        var data: [String: Any] = ["url": url, "title": snapshot["title"] ?? "", "outline": snapshot["outline"] ?? [],
            "representativeExcerpts": excerpts, "localPreparationTruncated": snapshot["truncated"] ?? false,
            "liveUpdating": isLiveUpdatingPage,
            "scope": scopeNote]
        data["captions"] = snapshot["captions"]
        data["videoLearningMetadata"] = snapshot["videoLearningMetadata"]
        data["originalReferenceCaptions"] = originalCaptions.context(for: url)
        if videoTimelineEnabled { data["timelinePlan"] = snapshot["timelinePlan"] }
        if let videoTip, Date() < videoTipUntil { data["currentlyDisplayedVideoTip"] = videoTip }
        if remembers, !memoryLoadFailed { data["relatedMemory"] = relatedMemory(url).map { ["title": $0.title, "text": $0.text, "kind": $0.kind, "capturedAt": ISO8601DateFormatter().string(from: $0.capturedAt)] } }
        return (try? String(decoding: JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]), as: UTF8.self)) ?? ""
    }
    func rememberDiscussion(url: String, question: String, answer: String, scope: String? = nil, title: String? = nil) {
        guard remembers, !memoryLoadFailed, allows(url) else { return }
        let sourceTitle = title ?? (snapshot["url"] as? String == url ? snapshot["title"] as? String : nil) ?? "讨论"
        do { try store.record(url: url, title: sourceTitle, text: "问题：\(String(question.prefix(600)))\n讨论：\(String(answer.prefix(1400)))", kind: "discussion", scopeID: scope ?? scopeID); memoryCount = store.entries.count }
        catch { memoryLoadFailed = true; learningError = "讨论记忆暂时无法保存，已暂停写入。" }
    }
}
