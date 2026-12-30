import Foundation
import SafariPiCore

/// Single cancellable current-page candidate with bounded refresh retries when a page updates mid-preparation.
@MainActor
final class ProactiveLearningCoordinator {
    static let maxStaleRetries = 2

    private let tabs: SafariTabMonitor
    private let backend: PiRpcClient
    private var task: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var generation = 0
    private var staleRetriesByKey: [String: Int] = [:]
    private var waitingForVideoTimeline = false
    var isVisible: () -> Bool = { false }

    init(tabs: SafariTabMonitor, backend: PiRpcClient) {
        self.tabs = tabs
        self.backend = backend
    }

    func cancel() {
        generation += 1
        let hadPending = task != nil || retryTask != nil
        task?.cancel(); task = nil
        retryTask?.cancel(); retryTask = nil
        waitingForVideoTimeline = false
        let staleStatus = [
            "正在等待页面稳定…", "准备生成页面摘要…", "正在生成页面导读…", "正在读取视频字幕并准备重点弹幕…",
            "Waiting for page to settle…", "Preparing page summary…", "Preparing page overview…", "Loading subtitles & preparing video cues…"
        ].contains(tabs.companion.proactiveStatus)
        if (hadPending || staleStatus) && backend.proactiveNonce == nil {
            tabs.companion.setProactiveStatus("")
        }
        backend.cancelCompanionIntro()
    }

    private func retryKey(scope: String, tab: TrackedTabInfo?) -> String? {
        guard let tab, let key = ProactiveLearningGate.pageKey(scope: scope, url: tab.url) else { return nil }
        return key
    }

    private func isCurrent(_ context: [String: Any]) -> Bool {
        guard !tabs.workspace.isViewingHistoricalOverride,
              tabs.automaticReadingPermitted, let active = tabs.registry.activeTab else { return false }
        let contextURL = context["url"] as? String ?? ""
        return active.id == context["tabId"] as? String &&
            CompanionPrivacy.sameDocumentURL(active.url, contextURL) &&
            tabs.companion.currentPageTabID == active.id &&
            CompanionPrivacy.sameDocumentURL(tabs.companion.currentURL ?? "", contextURL) &&
            tabs.companion.scopeID == context["scope"] as? String &&
            backend.conversationScope == tabs.companion.scopeID
    }

    /// Less fragile target check for validating an already-generated intro: brief foreground switch
    /// to another window does not discard a completed intro as long as Safari stays on the exact same document.
    private func isSameLiveTarget(_ context: [String: Any]) -> Bool {
        guard !tabs.workspace.isViewingHistoricalOverride,
              tabs.isAutoTrackingEnabled, !tabs.automationBlocked, tabs.companion.safetyPauseReason == nil,
              let active = tabs.registry.activeTab else { return false }
        let contextURL = context["url"] as? String ?? ""
        return active.id == context["tabId"] as? String &&
            CompanionPrivacy.sameDocumentURL(active.url, contextURL) &&
            tabs.companion.currentPageTabID == active.id &&
            CompanionPrivacy.sameDocumentURL(tabs.companion.currentURL ?? "", contextURL) &&
            tabs.companion.scopeID == context["scope"] as? String &&
            backend.conversationScope == tabs.companion.scopeID
    }

    func consider(settleSeconds: Double? = nil) {
        guard !tabs.workspace.isViewingHistoricalOverride,
              !tabs.workspace.isContextPinned,
              !tabs.workspace.isAutoContinuedOnCurrentTab(url: tabs.registry.activeTab?.url) else {
            if backend.proactiveNonce == nil { tabs.companion.setProactiveStatus("") }
            return
        }
        guard task == nil, retryTask == nil, isVisible(), tabs.automaticReadingPermitted, tabs.companion.automaticAIEnabled else { return }
        let activeURL = tabs.registry.activeTab?.url
        let isReload = tabs.companion.isPendingReloadIntro
        if backend.shouldSuppressProactiveIntro(forURL: activeURL, allowReloadRefresh: isReload) {
            tabs.companion.setProactiveStatus("")
            return
        }
        if let reason = tabs.companion.proactiveEligibilityStatus { tabs.companion.setProactiveStatus(reason); return }
        guard let initial = tabs.companion.proactiveContext(), isCurrent(initial) else { return }
        if let reason = backend.proactiveWaitReason(scope: tabs.companion.scopeID) { tabs.companion.setProactiveStatus(reason); return }
        let expected = generation
        let attemptCount = retryKey(scope: tabs.companion.scopeID, tab: tabs.registry.activeTab).flatMap { staleRetriesByKey[$0] } ?? 0
        let lang = tabs.companion.resolvedLanguage
        let baseSettle = settleSeconds ?? (tabs.companion.isLiveUpdatingPage ? 0.6 : 0.25)
        let awaitTimeline = tabs.companion.hasVideo && tabs.companion.videoTimelineEnabled && tabs.companion.snapshot["timelinePlan"] == nil && !tabs.companion.videoTimelineSettled
        waitingForVideoTimeline = awaitTimeline
        let effectiveSettle = awaitTimeline ? max(baseSettle, 1.8) : baseSettle
        tabs.companion.setProactiveStatus(
            awaitTimeline
                ? L10n.t("正在读取视频字幕并准备重点弹幕…", "Loading subtitles & preparing video cues…", lang)
                : (isReload
                    ? L10n.t("检测到页面刷新，准备重新总结…", "Page refreshed; preparing updated overview…", lang)
                    : (attemptCount > 0
                        ? L10n.t("页面已更新，正在重新生成导读（第 \(attemptCount + 1) 次）…", "Page updated; regenerating overview (attempt \(attemptCount + 1))…", lang)
                        : (tabs.companion.isLiveUpdatingPage
                            ? L10n.t("正在等待页面稳定…", "Waiting for page to settle…", lang)
                            : L10n.t("准备生成页面导读…", "Preparing page overview…", lang))))
        )
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.generation == expected {
                    self.task = nil
                    self.waitingForVideoTimeline = false
                }
            }
            do { try await Task.sleep(for: .seconds(effectiveSettle)) } catch { return }
            guard expected == self.generation, !Task.isCancelled else { return }
            self.waitingForVideoTimeline = false
            let reloadNow = self.tabs.companion.isPendingReloadIntro
            guard self.isVisible(),
                  !self.backend.shouldSuppressProactiveIntro(forURL: self.tabs.registry.activeTab?.url, allowReloadRefresh: reloadNow),
                  self.tabs.companion.automaticAIEnabled else {
                if self.backend.proactiveNonce == nil { self.tabs.companion.setProactiveStatus("") }
                return
            }
            // Always take the LATEST snapshot after settling instead of aborting if the page updated during the settle wait.
            guard let latest = self.tabs.companion.proactiveContext(), self.isCurrent(latest) else {
                if self.backend.proactiveNonce == nil {
                    self.tabs.companion.setProactiveStatus(self.tabs.companion.proactiveEligibilityStatus ?? "")
                }
                return
            }
            if let reason = self.backend.proactiveWaitReason(scope: self.tabs.companion.scopeID) { self.tabs.companion.setProactiveStatus(reason); return }
            await self.backend.prepareCompanionIntro(scope: self.tabs.companion.scopeID, pageURL: latest["url"] as? String, allowReloadRefresh: reloadNow)
        }
    }

    func handlePageReloaded() {
        task?.cancel(); task = nil
        retryTask?.cancel(); retryTask = nil
        waitingForVideoTimeline = false
        consider(settleSeconds: 0.8)
    }

    func handleVideoTimelineSettled() {
        guard waitingForVideoTimeline, task != nil, backend.proactiveNonce == nil else { return }
        task?.cancel(); task = nil
        waitingForVideoTimeline = false
        consider(settleSeconds: 0.05)
    }

    func handleIntroCommitted(scope: String) {
        if let key = retryKey(scope: scope, tab: tabs.registry.activeTab) {
            staleRetriesByKey.removeValue(forKey: key)
        }
        if let doc = tabs.companion.snapshot["documentId"] as? String {
            tabs.companion.consumeReloadRefresh(documentID: doc)
        }
        tabs.companion.clearProactiveFailed()
    }

    func handleIntroCancelled(scope: String, url: String) {
        tabs.companion.forgetProactiveAttempt(scope: scope, url: url)
    }

    func handleIntroFailed(scope: String, url: String, code: String) {
        _ = (scope, url, code)
        tabs.companion.markProactiveFailed()
    }

    /// When a page mutates/re-mounts while preparing an intro, refresh Safari's latest snapshot and retry
    /// up to `maxStaleRetries` times (3 total attempts) using the latest content instead of giving up without an intro.
    func handlePageChangedDuringIntro(scope: String) -> Bool {
        let isReload = tabs.companion.isPendingReloadIntro
        guard !tabs.workspace.isViewingHistoricalOverride,
              isVisible(), tabs.companion.automaticAIEnabled,
              !backend.shouldSuppressProactiveIntro(forURL: tabs.registry.activeTab?.url, allowReloadRefresh: isReload),
              scope == tabs.companion.scopeID, scope == backend.conversationScope else { return false }
        let key = retryKey(scope: scope, tab: tabs.registry.activeTab) ?? (scope + "\n" + (tabs.registry.activeTab?.id ?? ""))
        let used = staleRetriesByKey[key] ?? 0
        let lang = tabs.companion.resolvedLanguage
        guard used < Self.maxStaleRetries else {
            tabs.companion.markProactiveFailed()
            tabs.companion.setProactiveStatus(L10n.t("页面持续变化，可点“重新读取”刷新。", "Page kept changing; click Retry to refresh.", lang))
            return false
        }
        let nextAttempt = used + 1
        if staleRetriesByKey.count > 256 { staleRetriesByKey.removeAll() }
        staleRetriesByKey[key] = nextAttempt

        let expected = generation
        task?.cancel(); task = nil
        retryTask?.cancel()
        waitingForVideoTimeline = false
        tabs.companion.resetProactiveAttemptForCurrentPage()
        tabs.companion.setProactiveStatus(L10n.t("页面已更新，正在重新读取（第 \(nextAttempt + 1) 次）…", "Page updated; re-reading (attempt \(nextAttempt + 1))…", lang))

        retryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == expected { self.retryTask = nil } }
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard expected == self.generation, !Task.isCancelled, self.isVisible(),
                  !self.backend.shouldSuppressProactiveIntro(forURL: self.tabs.registry.activeTab?.url, allowReloadRefresh: self.tabs.companion.isPendingReloadIntro),
                  self.tabs.companion.automaticAIEnabled else { return }
            await self.tabs.refreshNow(force: true, workspace: false)
            guard expected == self.generation, !Task.isCancelled, let active = self.tabs.registry.activeTab else { return }
            await self.tabs.companion.prepare(active, force: true, mayContinue: {
                expected == self.generation && !Task.isCancelled && self.tabs.registry.activeTab?.id == active.id
            })
            guard expected == self.generation, !Task.isCancelled else { return }
            self.tabs.companion.resetProactiveAttemptForCurrentPage()
            self.retryTask = nil
            self.consider(settleSeconds: 1.0)
        }
        return true
    }

    func handle(operation: String, args: [String: Any]) async -> [String: Any] {
        guard !tabs.workspace.isViewingHistoricalOverride,
              tabs.companion.automaticAIEnabled,
              !backend.shouldSuppressProactiveIntro(forURL: tabs.registry.activeTab?.url, allowReloadRefresh: tabs.companion.isPendingReloadIntro),
              let nonce = args["nonce"] as? String, let scope = args["scope"] as? String,
              scope == tabs.companion.scopeID, scope == backend.conversationScope,
              backend.isIssuedProactiveRequest(nonce, scope: scope) else { return ["ok": false, "error": L10n.t("当前准备已取消", "Overview preparation cancelled", L10n.resolved())] }

        let key = retryKey(scope: scope, tab: tabs.registry.activeTab)
        let isFinalAttempt = (key.flatMap { staleRetriesByKey[$0] } ?? 0) >= Self.maxStaleRetries

        if operation == "intro_context", isVisible(), tabs.automaticReadingPermitted,
           let context = tabs.companion.proactiveContext(), isCurrent(context) {
            let valid = await tabs.companion.validateProactiveContext(context, allowRootReplacement: isFinalAttempt)
            guard valid, isCurrent(context), isVisible(), tabs.companion.automaticAIEnabled,
                  backend.isIssuedProactiveRequest(nonce, scope: scope),
                  tabs.companion.admitProactiveAttempt() else { return ["ok": false, "error": L10n.t("来源已变化或本次准备预算不可用", "Source changed or preparation budget unavailable", L10n.resolved())] }
            backend.bindProactiveContext(context, nonce: nonce)
            return ["ok": true, "data": context]
        }
        if operation == "intro_validate", let frozen = backend.frozenProactiveContext(nonce), isSameLiveTarget(frozen) {
            let valid = await tabs.companion.validateProactiveContext(frozen, allowRootReplacement: isFinalAttempt)
            return ["ok": true, "data": ["valid": valid && isSameLiveTarget(frozen) && tabs.companion.automaticAIEnabled && backend.isIssuedProactiveRequest(nonce, scope: scope)]]
        }
        return ["ok": false, "error": L10n.t("这页本次不再自动准备", "Auto-overview skipped for this page", L10n.resolved())]
    }
}
