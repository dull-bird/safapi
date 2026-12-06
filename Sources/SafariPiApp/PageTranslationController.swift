import Combine
import Foundation
import SafariPiCore

@MainActor
final class PageTranslationController: ObservableObject {
    @Published private(set) var mode: PageTranslationMode = .off
    @Published var targetLanguage: PageTranslationTargetLanguage {
        didSet {
            defaults.set(targetLanguage.rawValue, forKey: Self.targetLangDefaultsKey)
        }
    }
    @Published private(set) var resolvedLanguage: PageTranslationTargetLanguage = .zhHans
    @Published private(set) var selectedModelKey: String = "follow"
    @Published private(set) var lastUsedModelLabel: String?
    @Published private(set) var isTranslating = false
    @Published private(set) var translatedCount = 0
    @Published private(set) var totalCount = 0
    @Published private(set) var statusMessage: String?

    private static let targetLangDefaultsKey = "SafaPi.translationTargetLanguage"
    private static let modelKeyPrefix = "SafaPi.translationModel."
    private static let maxWorkerConcurrency = 3

    private let tabs: SafariTabMonitor
    private let backend: PiRpcClient
    private let bridge: AppleEventsSafariBridge
    private let preferences: CompanionPreferences
    private let defaults: UserDefaults

    private var activeTask: Task<Void, Never>?
    private var scrollWatchTask: Task<Void, Never>?
    private var activeNonce = UUID()
    private var activeDocKey: String?
    private var currentDocumentID: String?
    private var currentPageURL: String?
    private var skippedElementIDsInSession: Set<String> = []
    private var cancellables: Set<AnyCancellable> = []

    init(
        tabs: SafariTabMonitor,
        backend: PiRpcClient,
        bridge: AppleEventsSafariBridge,
        preferences: CompanionPreferences,
        defaults: UserDefaults = .standard
    ) {
        self.tabs = tabs
        self.backend = backend
        self.bridge = bridge
        self.preferences = preferences
        self.defaults = defaults
        let savedRaw = defaults.string(forKey: Self.targetLangDefaultsKey)
        self.targetLanguage = savedRaw.flatMap(PageTranslationTargetLanguage.init(rawValue:)) ?? .auto
        self.selectedModelKey = Self.loadModelKey(defaults: defaults, backend: backend.activeBackend)

        tabs.$registry
            .map(\.activeTab?.url)
            .removeDuplicates()
            .sink { [weak self] url in
                self?.syncActivePage(url: url)
            }
            .store(in: &cancellables)

        backend.$activeBackend
            .removeDuplicates()
            .sink { [weak self] kind in
                guard let self else { return }
                self.selectedModelKey = Self.loadModelKey(defaults: self.defaults, backend: kind)
                self.lastUsedModelLabel = nil
            }
            .store(in: &cancellables)
    }

    private static func modelDefaultsKey(for backend: AgentBackendKind) -> String {
        modelKeyPrefix + backend.rawValue
    }

    private static func loadModelKey(defaults: UserDefaults, backend: AgentBackendKind) -> String {
        let raw = defaults.string(forKey: modelDefaultsKey(for: backend))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw! : "follow"
    }

    func selectModel(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.isEmpty ? "follow" : trimmed
        defaults.set(normalized, forKey: Self.modelDefaultsKey(for: backend.activeBackend))
        selectedModelKey = normalized
        lastUsedModelLabel = nil
    }

    func currentModelMenuLabel(for lang: ResolvedAppLanguage) -> String {
        if selectedModelKey == "follow" {
            if let active = backend.sessionState?.model {
                return L10n.t("跟随当前（\(active.displayName)）", "Follow Chat (\(active.displayName))", lang)
            }
            return L10n.t("跟随当前对话模型", "Follow Chat Model", lang)
        }
        if selectedModelKey == "auto" {
            let candidates = backend.availableModels.map { (id: $0.id, name: $0.displayName) }
            if let picked = PageTranslationModelSelector.selectFastestModel(from: candidates) {
                let label = picked.name.isEmpty ? picked.id : picked.name
                return L10n.t("自动最快（\(label)）", "Auto Fastest (\(label))", lang)
            }
            if let lastUsedModelLabel, !lastUsedModelLabel.isEmpty {
                return L10n.t("自动最快（\(lastUsedModelLabel)）", "Auto Fastest (\(lastUsedModelLabel))", lang)
            }
            return L10n.t("自动选择最快/最省", "Auto Fastest / Cheapest", lang)
        }
        if let matched = backend.availableModels.first(where: { $0.qualifiedKey == selectedModelKey || $0.id == selectedModelKey }) {
            return matched.displayName
        }
        if let slash = selectedModelKey.firstIndex(of: "/") {
            return String(selectedModelKey[selectedModelKey.index(after: slash)...])
        }
        return selectedModelKey
    }

    private func activeModelShortBadge() -> String? {
        if selectedModelKey == "follow" {
            return lastUsedModelLabel ?? backend.sessionState?.model?.displayName
        }
        if let lastUsedModelLabel, !lastUsedModelLabel.isEmpty {
            return lastUsedModelLabel
        }
        if selectedModelKey == "auto" {
            let candidates = backend.availableModels.map { (id: $0.id, name: $0.displayName) }
            if let picked = PageTranslationModelSelector.selectFastestModel(from: candidates) {
                return picked.name.isEmpty ? picked.id : picked.name
            }
            return nil
        }
        return currentModelMenuLabel(for: preferences.resolvedLanguage)
    }

    func syncActivePage(url: String?) {
        let nextKey = Self.canonicalDocKey(url)
        guard nextKey != activeDocKey else { return }
        activeTask?.cancel()
        activeTask = nil
        scrollWatchTask?.cancel()
        scrollWatchTask = nil
        activeNonce = UUID()
        isTranslating = false
        mode = .off
        translatedCount = 0
        totalCount = 0
        statusMessage = nil
        activeDocKey = nextKey
        currentDocumentID = nil
        currentPageURL = nil
        skippedElementIDsInSession.removeAll()
    }

    func selectTargetLanguage(_ next: PageTranslationTargetLanguage) {
        guard targetLanguage != next else { return }
        targetLanguage = next
        skippedElementIDsInSession.removeAll()
        if mode != .off {
            translateCurrentPage(mode: mode, fullPage: false)
        }
    }

    func stopTranslation() {
        activeTask?.cancel()
        activeTask = nil
        scrollWatchTask?.cancel()
        scrollWatchTask = nil
        activeNonce = UUID()
        isTranslating = false
        statusMessage = nil
        backend.cancelAllTranslationBatches()
    }

    func switchMode(_ newMode: PageTranslationMode) {
        if newMode == .off {
            stopTranslation()
            mode = .off
            translatedCount = 0
            totalCount = 0
            statusMessage = nil
            skippedElementIDsInSession.removeAll()
            guard let tab = tabs.registry.activeTab else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await self.bridge.pageOperation(tab: tab, request: [
                    "operation": "translate_set_mode",
                    "mode": "off",
                    "targetLang": self.resolvedLanguage.rawValue
                ])
            }
            return
        }

        if isTranslating {
            mode = newMode
            guard let tab = tabs.registry.activeTab else { return }
            let targetRaw = resolvedLanguage.rawValue
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await self.bridge.pageOperation(tab: tab, request: [
                    "operation": "translate_set_mode",
                    "mode": newMode.rawValue,
                    "targetLang": targetRaw
                ])
            }
            return
        }

        translateCurrentPage(mode: newMode, fullPage: false)
    }

    func translateCurrentPage(mode requestedMode: PageTranslationMode, fullPage: Bool = false) {
        if requestedMode == .off {
            switchMode(.off)
            return
        }
        guard let tab = tabs.registry.activeTab else {
            statusMessage = L10n.t("未检测到当前 Safari 网页", "No active Safari page detected", preferences.resolvedLanguage)
            return
        }
        guard CompanionPrivacy.canonicalURL(tab.url) != nil, SafariBrowserPolicy.publicWebURL(tab.url) != nil else {
            statusMessage = L10n.t("敏感或非公开网页不支持自动整页翻译", "Translation is disabled on login, mail, or private pages", preferences.resolvedLanguage)
            return
        }

        activeTask?.cancel()
        scrollWatchTask?.cancel()
        scrollWatchTask = nil
        skippedElementIDsInSession.removeAll()
        let nonce = UUID()
        activeNonce = nonce
        mode = requestedMode
        isTranslating = true
        statusMessage = L10n.t("正在提取当前视口段落…", "Collecting visible paragraphs…", preferences.resolvedLanguage)

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeNonce == nonce {
                    self.isTranslating = false
                    self.activeTask = nil
                }
            }
            await self.runPageTranslation(tab: tab, requestedMode: requestedMode, fullPage: fullPage, nonce: nonce)
        }
    }

    func translateSelection(_ attachment: SafariContextAttachment, rect: [String: Double]?) {
        guard case .webSelection(let text, _, let url) = attachment,
              let tab = tabs.registry.activeTab,
              CompanionPrivacy.sameDocumentURL(tab.url, url) || url.isEmpty else { return }

        let lang = preferences.resolvedLanguage
        let resolved = targetLanguage.resolve(sampleText: text)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.backend.startIfNeeded()
                let scope = self.backend.conversationScope
                let batchPayload: [String: Any] = [
                    "url": tab.url,
                    "title": tab.title,
                    "documentId": "selection",
                    "targetLanguage": resolved.promptLanguageName,
                    "preferredModel": self.selectedModelKey,
                    "blocks": [
                        ["elementId": "sel1", "kind": "paragraph", "text": String(text.prefix(1800))]
                    ]
                ]
                let batchResult = try await self.backend.requestTranslationBatch(scope: scope, payload: batchPayload)
                if let usedModel = batchResult.modelName {
                    self.lastUsedModelLabel = usedModel
                }
                guard let translated = batchResult.translations["sel1"], !translated.isEmpty else { return }
                var bubbleRequest: [String: Any] = [
                    "operation": "selection_translation_show",
                    "sourceText": text,
                    "translatedText": translated,
                    "lang": lang.rawValue
                ]
                if let rect {
                    bubbleRequest["rect"] = rect
                }
                _ = try? await self.bridge.pageOperation(tab: tab, request: bubbleRequest)
            } catch {
                self.statusMessage = L10n.t("划词翻译失败：\(error.localizedDescription)", "Selection translation failed: \(error.localizedDescription)", lang)
            }
        }
    }

    func handleAgentTool(args: [String: Any]) async -> [String: Any] {
        let actionRaw = args["action"] as? String ?? "bilingual"
        guard let targetMode = PageTranslationMode(rawValue: actionRaw) else {
            return ["ok": false, "error": "Unsupported translation mode"]
        }
        if let rawLang = args["targetLanguage"] as? String,
           let parsedLang = PageTranslationTargetLanguage(rawValue: rawLang) {
            targetLanguage = parsedLang
        }
        switchMode(targetMode)
        return [
            "ok": true,
            "data": [
                "mode": targetMode.rawValue,
                "targetLanguage": targetLanguage.rawValue,
                "pluginFree": true
            ]
        ]
    }

    private func collectBlocks(tab: TrackedTabInfo, targetLangRaw: String, viewportOnly: Bool) async throws -> [String: Any] {
        var req: [String: Any] = [
            "operation": "translate_collect",
            "targetLang": targetLangRaw,
            "viewportOnly": viewportOnly
        ]
        if let extract = tabs.sitePacks.matchedPack(for: tab.url, title: tab.title, pageKind: "web", hasVideo: false)?.extract?.toBridgeDictionary(),
           !extract.isEmpty {
            req["siteExtract"] = extract
        }
        return try await bridge.pageOperation(tab: tab, request: req)
    }

    private static func decodeBlocks(from collected: [String: Any]) -> [PageTranslationBlock] {
        let rawBlocks = collected["blocks"] as? [[String: Any]] ?? []
        return rawBlocks.compactMap { row -> PageTranslationBlock? in
            guard let eid = row["elementId"] as? String,
                  let text = row["text"] as? String else { return nil }
            return PageTranslationBlock(
                elementId: eid,
                kind: row["kind"] as? String ?? "paragraph",
                text: text,
                inViewport: row["inViewport"] as? Bool ?? false,
                nearViewport: row["nearViewport"] as? Bool ?? false,
                top: row["top"] as? Double ?? 0
            )
        }
    }

    private func runPageTranslation(tab: TrackedTabInfo, requestedMode: PageTranslationMode, fullPage: Bool, nonce: UUID) async {
        let appLang = preferences.resolvedLanguage
        do {
            var collected = try await collectBlocks(tab: tab, targetLangRaw: targetLanguage.rawValue, viewportOnly: !fullPage)
            guard !Task.isCancelled, activeNonce == nonce else { return }

            let sampleText = collected["sampleText"] as? String ?? ""
            let effectiveLang = targetLanguage.resolve(sampleText: sampleText)
            resolvedLanguage = effectiveLang

            if effectiveLang.rawValue != targetLanguage.rawValue {
                collected = try await collectBlocks(tab: tab, targetLangRaw: effectiveLang.rawValue, viewportOnly: !fullPage)
                guard !Task.isCancelled, activeNonce == nonce else { return }
            }

            let docID = collected["documentId"] as? String ?? ""
            let liveURL = collected["url"] as? String ?? tab.url
            activeDocKey = Self.canonicalDocKey(liveURL)
            currentDocumentID = docID
            currentPageURL = liveURL

            let cachedCount = collected["cachedCount"] as? Int ?? 0
            if cachedCount > 0 {
                _ = try? await bridge.pageOperation(tab: tab, request: [
                    "operation": "translate_set_mode",
                    "mode": self.mode.rawValue,
                    "targetLang": effectiveLang.rawValue
                ])
            }

            let blocks = Self.decodeBlocks(from: collected).filter { !skippedElementIDsInSession.contains($0.elementId) }
            let batches = fullPage
                ? PageTranslationPlanner.planBatches(
                    blocks: blocks,
                    target: effectiveLang,
                    maxBlocksPerBatch: 8,
                    maxCharsPerBatch: 2000,
                    maxTotalBlocks: 120,
                    firstBatchMaxBlocks: 4,
                    firstBatchMaxChars: 1000
                )
                : PageTranslationPlanner.planViewportBatches(blocks: blocks, target: effectiveLang)

            if batches.isEmpty {
                translatedCount = cachedCount
                totalCount = cachedCount
                statusMessage = cachedCount > 0
                    ? nil
                    : L10n.t("当前页面已符合目标语言或无可翻译段落", "Page already matches target language", appLang)
                if mode != .off && !fullPage {
                    startScrollWatcher(for: liveURL, documentID: docID, target: effectiveLang)
                }
                return
            }

            let plannedTotal = batches.reduce(0) { $0 + $1.items.count }
            translatedCount = cachedCount
            totalCount = cachedCount + plannedTotal
            statusMessage = L10n.t("正在连接翻译模型…", "Connecting translation backend…", appLang)

            try await backend.startIfNeeded()
            guard !Task.isCancelled, activeNonce == nonce else { return }

            try await runBatchesConcurrently(
                batches,
                tab: tab,
                liveURL: liveURL,
                docID: docID,
                effectiveLang: effectiveLang,
                nonce: nonce
            )
            guard !Task.isCancelled, activeNonce == nonce else { return }

            statusMessage = nil
            if mode != .off && !fullPage {
                startScrollWatcher(for: liveURL, documentID: docID, target: effectiveLang)
            }
        } catch is CancellationError {
            statusMessage = nil
        } catch {
            if !Task.isCancelled, activeNonce == nonce {
                statusMessage = L10n.t("翻译受阻：\(error.localizedDescription)", "Translation failed: \(error.localizedDescription)", appLang)
            }
        }
    }

    private func runBatchesConcurrently(
        _ batches: [PageTranslationBatch],
        tab: TrackedTabInfo,
        liveURL: String,
        docID: String,
        effectiveLang: PageTranslationTargetLanguage,
        nonce: UUID
    ) async throws {
        let appLang = preferences.resolvedLanguage
        let scope = backend.conversationScope
        let badge = activeModelShortBadge()
        if let badge, !badge.isEmpty {
            statusMessage = L10n.t(
                "正在并发翻译 \(translatedCount)/\(totalCount) 段（\(badge)）…",
                "Translating \(translatedCount)/\(totalCount) (\(badge))…",
                appLang
            )
        } else {
            statusMessage = L10n.t(
                "正在并发翻译 \(translatedCount)/\(totalCount) 段…",
                "Translating \(translatedCount)/\(totalCount)…",
                appLang
            )
        }

        let initialCount = min(Self.maxWorkerConcurrency, batches.count)
        var nextIndex = 0
        var firstError: Error?
        var appliedAny = false
        let title = tab.title
        let targetName = effectiveLang.promptLanguageName
        let modelKey = selectedModelKey
        let backendRef = backend

        try await withThrowingTaskGroup(of: (Int, Result<TranslationBatchResult, Error>).self) { group in
            for _ in 0..<initialCount {
                let idx = nextIndex
                let blockRows: [[String: String]] = batches[idx].items.map {
                    ["elementId": $0.elementId, "kind": $0.kind, "text": $0.text]
                }
                group.addTask {
                    await Self.executeBatchTask(
                        index: idx,
                        backend: backendRef,
                        scope: scope,
                        liveURL: liveURL,
                        title: title,
                        docID: docID,
                        targetName: targetName,
                        modelKey: modelKey,
                        blockRows: blockRows
                    )
                }
                nextIndex += 1
            }

            for try await (idx, outcome) in group {
                if Task.isCancelled || activeNonce != nonce {
                    group.cancelAll()
                    throw CancellationError()
                }
                guard let liveActive = tabs.registry.activeTab,
                      liveActive.id == tab.id,
                      CompanionPrivacy.sameDocumentURL(liveActive.url, liveURL) else {
                    group.cancelAll()
                    return
                }

                if nextIndex < batches.count {
                    let enqueueIdx = nextIndex
                    let blockRows: [[String: String]] = batches[enqueueIdx].items.map {
                        ["elementId": $0.elementId, "kind": $0.kind, "text": $0.text]
                    }
                    group.addTask {
                        await Self.executeBatchTask(
                            index: enqueueIdx,
                            backend: backendRef,
                            scope: scope,
                            liveURL: liveURL,
                            title: title,
                            docID: docID,
                            targetName: targetName,
                            modelKey: modelKey,
                            blockRows: blockRows
                        )
                    }
                    nextIndex += 1
                }

                switch outcome {
                case .success(let batchResult):
                    if let usedModel = batchResult.modelName {
                        lastUsedModelLabel = usedModel
                    }
                    let batch = batches[idx]
                    var applyItems: [[String: String]] = []
                    for item in batch.items {
                        if let tr = batchResult.translations[item.elementId], !tr.isEmpty {
                            applyItems.append(["elementId": item.elementId, "text": tr])
                        } else {
                            skippedElementIDsInSession.insert(item.elementId)
                        }
                    }
                    if !applyItems.isEmpty {
                        let appliedRes = try await bridge.pageOperation(tab: tab, request: [
                            "operation": "translate_apply",
                            "url": liveURL,
                            "documentId": docID,
                            "targetLang": effectiveLang.rawValue,
                            "mode": self.mode.rawValue,
                            "items": applyItems
                        ])
                        let applied = appliedRes["applied"] as? Int ?? applyItems.count
                        translatedCount += applied
                        appliedAny = appliedAny || applied > 0
                    }
                    let currentBadge = activeModelShortBadge()
                    if let currentBadge, !currentBadge.isEmpty {
                        statusMessage = L10n.t(
                            "正在并发翻译 \(translatedCount)/\(totalCount) 段（\(currentBadge)）…",
                            "Translating \(translatedCount)/\(totalCount) (\(currentBadge))…",
                            appLang
                        )
                    } else {
                        statusMessage = L10n.t(
                            "正在并发翻译 \(translatedCount)/\(totalCount) 段…",
                            "Translating \(translatedCount)/\(totalCount)…",
                            appLang
                        )
                    }
                case .failure(let error):
                    if error is CancellationError {
                        group.cancelAll()
                        throw CancellationError()
                    }
                    if firstError == nil {
                        firstError = error
                    }
                    for item in batches[idx].items {
                        skippedElementIDsInSession.insert(item.elementId)
                    }
                }
            }
        }

        if !appliedAny, let firstError {
            throw firstError
        }
    }

    private func startScrollWatcher(for watchedURL: String, documentID docID: String, target: PageTranslationTargetLanguage) {
        scrollWatchTask?.cancel()
        let generation = activeNonce
        scrollWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
                guard let self, !Task.isCancelled, self.activeNonce == generation, self.mode != .off else { return }
                guard !self.isTranslating,
                      self.tabs.isSafariFrontmost,
                      self.backend.connectionState == .ready,
                      self.backend.nativeScopeBound,
                      !self.backend.isSwitchingConversation else { continue }
                guard let tab = self.tabs.registry.activeTab,
                      CompanionPrivacy.sameDocumentURL(tab.url, watchedURL) else { return }

                do {
                    let collected = try await self.collectBlocks(tab: tab, targetLangRaw: target.rawValue, viewportOnly: true)
                    guard !Task.isCancelled, self.activeNonce == generation, self.mode != .off else { return }
                    guard (collected["documentId"] as? String) == docID else { return }

                    let candidates = Self.decodeBlocks(from: collected)
                        .filter { !self.skippedElementIDsInSession.contains($0.elementId) }
                    let batches = PageTranslationPlanner.planViewportBatches(blocks: candidates, target: target)
                    guard !batches.isEmpty else { continue }

                    self.isTranslating = true
                    defer {
                        if self.activeNonce == generation {
                            self.isTranslating = false
                            self.statusMessage = nil
                        }
                    }
                    let delta = batches.reduce(0) { $0 + $1.items.count }
                    self.totalCount = max(self.totalCount, self.translatedCount + delta)
                    try await self.runBatchesConcurrently(
                        batches,
                        tab: tab,
                        liveURL: watchedURL,
                        docID: docID,
                        effectiveLang: target,
                        nonce: generation
                    )
                } catch is CancellationError {
                    return
                } catch {
                    // Preserve already rendered viewport translations cleanly during passive scroll watching.
                }
            }
        }
    }

    @MainActor
    private static func executeBatchTask(
        index: Int,
        backend: PiRpcClient,
        scope: String,
        liveURL: String,
        title: String,
        docID: String,
        targetName: String,
        modelKey: String,
        blockRows: [[String: String]]
    ) async -> (Int, Result<TranslationBatchResult, Error>) {
        let batchPayload: [String: Any] = [
            "url": liveURL,
            "title": title,
            "documentId": docID,
            "targetLanguage": targetName,
            "preferredModel": modelKey,
            "blocks": blockRows
        ]
        do {
            let result = try await backend.requestTranslationBatch(scope: scope, payload: batchPayload)
            return (index, .success(result))
        } catch {
            return (index, .failure(error))
        }
    }

    private static func canonicalDocKey(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        guard var comps = URLComponents(string: raw) else {
            return raw.components(separatedBy: "#").first
        }
        comps.fragment = nil
        return comps.string ?? raw
    }
}
