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
        let staleStatus = tabs.companion.proactiveStatus == "正在等待页面稳定…" || tabs.companion.proactiveStatus == "准备生成页面摘要…"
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
        guard tabs.automaticReadingPermitted, let active = tabs.registry.activeTab else { return false }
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
        guard tabs.isAutoTrackingEnabled, !tabs.automationBlocked, tabs.companion.safetyPauseReason == nil,
              let active = tabs.registry.activeTab else { return false }
        let contextURL = context["url"] as? String ?? ""
        return active.id == context["tabId"] as? String &&
            CompanionPrivacy.sameDocumentURL(active.url, contextURL) &&
            tabs.companion.currentPageTabID == active.id &&
            CompanionPrivacy.sameDocumentURL(tabs.companion.currentURL ?? "", contextURL) &&
            tabs.companion.scopeID == context["scope"] as? String &&
            backend.conversationScope == tabs.companion.scopeID
    }

    func consider(settleSeconds: Double = 1.0) {
        guard task == nil, retryTask == nil, isVisible(), tabs.automaticReadingPermitted, tabs.companion.automaticAIEnabled else { return }
        if backend.hasActiveUserConversation {
            tabs.companion.setProactiveStatus("")
            return
        }
        if let reason = tabs.companion.proactiveEligibilityStatus { tabs.companion.setProactiveStatus(reason); return }
        guard let initial = tabs.companion.proactiveContext(), isCurrent(initial) else { return }
        if let reason = backend.proactiveWaitReason(scope: tabs.companion.scopeID) { tabs.companion.setProactiveStatus(reason); return }
        let expected = generation
        let attemptCount = retryKey(scope: tabs.companion.scopeID, tab: tabs.registry.activeTab).flatMap { staleRetriesByKey[$0] } ?? 0
        tabs.companion.setProactiveStatus(
            attemptCount > 0
                ? "页面已更新，正在重新生成摘要（第 \(attemptCount + 1) 次）…"
                : (tabs.companion.isLiveUpdatingPage ? "正在等待页面稳定…" : "准备生成页面摘要…")
        )
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == expected { self.task = nil } }
            do { try await Task.sleep(for: .seconds(settleSeconds)) } catch { return }
            guard expected == self.generation, !Task.isCancelled else { return }
            guard self.isVisible(),
                  !self.backend.hasActiveUserConversation,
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
            await self.backend.prepareCompanionIntro(scope: self.tabs.companion.scopeID)
        }
    }

    func handleIntroCommitted(scope: String) {
        if let key = retryKey(scope: scope, tab: tabs.registry.activeTab) {
            staleRetriesByKey.removeValue(forKey: key)
        }
    }

    /// When a page mutates/re-mounts while preparing an intro, refresh Safari's latest snapshot and retry
    /// up to `maxStaleRetries` times (3 total attempts) using the latest content instead of giving up without an intro.
    func handlePageChangedDuringIntro(scope: String) -> Bool {
        guard isVisible(), tabs.companion.automaticAIEnabled, !backend.hasActiveUserConversation,
              scope == tabs.companion.scopeID, scope == backend.conversationScope else { return false }
        let key = retryKey(scope: scope, tab: tabs.registry.activeTab) ?? (scope + "\n" + (tabs.registry.activeTab?.id ?? ""))
        let used = staleRetriesByKey[key] ?? 0
        guard used < Self.maxStaleRetries else {
            tabs.companion.setProactiveStatus("页面持续变化，可点“重新读取”刷新。")
            return false
        }
        let nextAttempt = used + 1
        if staleRetriesByKey.count > 256 { staleRetriesByKey.removeAll() }
        staleRetriesByKey[key] = nextAttempt

        let expected = generation
        task?.cancel(); task = nil
        retryTask?.cancel()
        tabs.companion.resetProactiveAttemptForCurrentPage()
        tabs.companion.setProactiveStatus("页面已更新，正在重新读取（第 \(nextAttempt + 1) 次）…")

        retryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == expected { self.retryTask = nil } }
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard expected == self.generation, !Task.isCancelled, self.isVisible(),
                  !self.backend.hasActiveUserConversation, self.tabs.companion.automaticAIEnabled else { return }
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
        guard tabs.companion.automaticAIEnabled,
              !backend.hasActiveUserConversation,
              let nonce = args["nonce"] as? String, let scope = args["scope"] as? String,
              scope == tabs.companion.scopeID, scope == backend.conversationScope,
              backend.isIssuedProactiveRequest(nonce, scope: scope) else { return ["ok": false, "error": "当前准备已取消"] }

        let key = retryKey(scope: scope, tab: tabs.registry.activeTab)
        let isFinalAttempt = (key.flatMap { staleRetriesByKey[$0] } ?? 0) >= Self.maxStaleRetries

        if operation == "intro_context", isVisible(), tabs.automaticReadingPermitted,
           let context = tabs.companion.proactiveContext(), isCurrent(context) {
            let valid = await tabs.companion.validateProactiveContext(context, allowRootReplacement: isFinalAttempt)
            guard valid, isCurrent(context), isVisible(), tabs.companion.automaticAIEnabled,
                  backend.isIssuedProactiveRequest(nonce, scope: scope),
                  tabs.companion.admitProactiveAttempt() else { return ["ok": false, "error": "来源已变化或本次准备预算不可用"] }
            backend.bindProactiveContext(context, nonce: nonce)
            return ["ok": true, "data": context]
        }
        if operation == "intro_validate", let frozen = backend.frozenProactiveContext(nonce), isSameLiveTarget(frozen) {
            let valid = await tabs.companion.validateProactiveContext(frozen, allowRootReplacement: isFinalAttempt)
            return ["ok": true, "data": ["valid": valid && isSameLiveTarget(frozen) && tabs.companion.automaticAIEnabled && backend.isIssuedProactiveRequest(nonce, scope: scope)]]
        }
        return ["ok": false, "error": "这页本次不再自动准备"]
    }
}
