import Combine
import Foundation
import SafariPiCore

struct AutoContinuationNotice: Equatable, Sendable {
    let scopeID: String
    let fromTitle: String
    let fromHost: String
    let continuedURL: String
    let kind: TabContextContinuationKind
}

@MainActor final class TopicWorkspace: ObservableObject {
    @Published private(set) var model = TopicConversations()
    @Published private(set) var scopeID = "standalone"
    @Published private(set) var title = "独立对话"
    @Published private(set) var activeNativeTabGroup: String?
    @Published private(set) var activePhysicalTab: SafariPhysicalTabID?
    @Published private(set) var isViewingHistoricalOverride = false
    @Published private(set) var isContextPinned = false
    @Published private(set) var autoContinuation: AutoContinuationNotice?
    @Published private(set) var workspaceFolderPath: String?

    let archive: ConversationArchive
    private let isEphemeral: () -> Bool
    private var manualSelection: (scopeID: String, tabSignature: String)?
    private var explicitTabScope: (scopeID: String, tabSignature: String)?
    private var pinnedOriginScopeID: String?
    private var physicalTabScopes: [String: String] = [:]
    private var physicalGenerationsByProfile: [String: String] = [:]
    var onChange: ((String) -> Void)?
    var onWorkspaceFolderChange: ((String, String?) -> Void)?

    init(
        archive: ConversationArchive = ConversationArchive(),
        isEphemeral: @escaping () -> Bool = { false }
    ) {
        self.archive = archive
        self.isEphemeral = isEphemeral
        self.workspaceFolderPath = archive.workspaceFolder(for: "standalone", ephemeral: isEphemeral())
    }

    private func syncWorkspaceFolderState() {
        let next = archive.workspaceFolder(for: scopeID, ephemeral: isEphemeral())
        if workspaceFolderPath != next {
            workspaceFolderPath = next
        }
    }

    private func tabSignature(
        for tab: TrackedTabInfo?,
        nativeTabGroup: String?,
        physicalTab: SafariPhysicalTabID? = nil
    ) -> String {
        let physicalKey = (physicalTab?.isValid == true) ? physicalTab!.compositeKey : ""
        return "\(physicalKey)\n\(tab?.id ?? "")\n\(tab?.url ?? "")\n\(nativeTabGroup ?? "")"
    }

    func reconcileLivePhysicalTabs(launchGeneration: String, profileID: String, liveTabIDs: Set<Int>) {
        acceptPhysicalGeneration(launchGeneration, profileID: profileID)
        let prefix = "ext:\(launchGeneration):\(profileID):"
        physicalTabScopes = physicalTabScopes.filter { key, _ in
            guard key.hasPrefix(prefix) else { return true }
            let rawID = String(key.dropFirst(prefix.count))
            guard let tabID = Int(rawID) else { return false }
            return liveTabIDs.contains(tabID)
        }
    }

    func scopeForPhysicalTab(_ physicalTab: SafariPhysicalTabID) -> String? {
        guard physicalTab.isValid else { return nil }
        return physicalTabScopes[physicalTab.compositeKey]
    }

    func linkOpenedPhysicalTab(_ physicalTab: SafariPhysicalTabID, toScope sourceScope: String) {
        guard physicalTab.isValid, activeNativeTabGroup == nil else { return }
        acceptPhysicalGeneration(physicalTab.launchGeneration, profileID: physicalTab.profileID)
        physicalTabScopes[physicalTab.compositeKey] = sourceScope
    }

    private func acceptPhysicalGeneration(_ generation: String, profileID: String) {
        if let previous = physicalGenerationsByProfile[profileID], previous != generation {
            let prefix = "ext:\(previous):\(profileID):"
            physicalTabScopes = physicalTabScopes.filter { !$0.key.hasPrefix(prefix) }
        }
        physicalGenerationsByProfile[profileID] = generation
    }

    func currentBindingKey(for tab: TrackedTabInfo?, nativeTabGroup: String?) -> String? {
        if let key = WebConversationIdentity.bindingKey(url: tab?.url, nativeTabGroup: nativeTabGroup) {
            return key
        }
        if tab == nil {
            return "standalone"
        }
        return nil
    }

    func contextHint(for scope: String, registry: SafariTabRegistry) -> ConversationContextHint? {
        // The registry/group already belongs to the newly selected context when
        // the backend saves its retiring scope. Keep the old archive identity;
        // never reconstruct it from another page just to fill missing metadata.
        guard scope == scopeID else { return nil }
        if isViewingHistoricalOverride && manualSelection?.scopeID == scope {
            // Preserve the historical conversation's original site/page/group identity.
            return nil
        }
        let ephemeral = isEphemeral()
        if isContextPinned && archive.record(for: scope, ephemeral: ephemeral) != nil {
            // Keep the pinned conversation's original site/icon identity stable while browsing across tabs.
            return nil
        }
        if let cont = autoContinuation, cont.scopeID == scope,
           archive.record(for: scope, ephemeral: ephemeral) != nil {
            // Keep the originating page's site/icon identity stable when auto-continued onto related pages.
            return nil
        }
        return ConversationContextHint(
            title: registry.activeTab?.title,
            url: registry.activeTab?.url,
            nativeTabGroup: activeNativeTabGroup
        )
    }

    func isAutoContinuedOnCurrentTab(url: String?) -> Bool {
        guard let cont = autoContinuation, cont.scopeID == scopeID, let url, !url.isEmpty else { return false }
        return CompanionPrivacy.sameDocumentURL(cont.continuedURL, url) || cont.continuedURL == url
    }

    func toggleContextPin(registry: SafariTabRegistry) {
        if isContextPinned {
            isContextPinned = false
            pinnedOriginScopeID = nil
            update(registry, nativeTabGroup: activeNativeTabGroup, physicalTab: activePhysicalTab)
            return
        }
        manualSelection = nil
        isViewingHistoricalOverride = false
        isContextPinned = true
        pinnedOriginScopeID = scopeID
        if let existing = archive.record(for: scopeID, ephemeral: isEphemeral()), !existing.title.isEmpty {
            title = existing.title
        }
        syncWorkspaceFolderState()
    }

    func setContextPinned(_ pinned: Bool, registry: SafariTabRegistry) {
        guard pinned != isContextPinned else { return }
        toggleContextPin(registry: registry)
    }

    func update(
        _ registry: SafariTabRegistry,
        nativeTabGroup: String? = nil,
        physicalTab: SafariPhysicalTabID? = nil,
        livePhysicalTabs: (launchGeneration: String, profileID: String, tabIDs: Set<Int>)? = nil
    ) {
        if let live = livePhysicalTabs {
            reconcileLivePhysicalTabs(
                launchGeneration: live.launchGeneration,
                profileID: live.profileID,
                liveTabIDs: live.tabIDs
            )
        }
        let validPhysicalTab = (physicalTab?.isValid == true) ? physicalTab : nil
        if let p = validPhysicalTab {
            acceptPhysicalGeneration(p.launchGeneration, profileID: p.profileID)
            activePhysicalTab = p
        } else {
            activePhysicalTab = nil
        }

        let cleanGroup = nativeTabGroup?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedGroup = (cleanGroup?.isEmpty == false) ? cleanGroup : nil
        activeNativeTabGroup = resolvedGroup

        let ephemeral = isEphemeral()
        let sig = tabSignature(for: registry.activeTab, nativeTabGroup: resolvedGroup, physicalTab: validPhysicalTab)

        if isContextPinned {
            manualSelection = nil
            isViewingHistoricalOverride = false
            if let pinned = pinnedOriginScopeID, pinned != scopeID {
                scopeID = pinned
                syncWorkspaceFolderState()
                onChange?(pinned)
            } else {
                syncWorkspaceFolderState()
            }
            return
        }

        if let manual = manualSelection {
            if manual.tabSignature == sig {
                isViewingHistoricalOverride = true
                title = archive.record(for: manual.scopeID, ephemeral: ephemeral)?.title ?? "历史对话"
                if manual.scopeID != scopeID {
                    scopeID = manual.scopeID
                    syncWorkspaceFolderState()
                    onChange?(manual.scopeID)
                } else {
                    syncWorkspaceFolderState()
                }
                return
            }
            manualSelection = nil
            isViewingHistoricalOverride = false
        }

        if let explicit = explicitTabScope {
            if explicit.tabSignature == sig {
                updateTitleForCurrentContext(registry: registry)
                if explicit.scopeID != scopeID {
                    scopeID = explicit.scopeID
                    syncWorkspaceFolderState()
                    onChange?(explicit.scopeID)
                } else {
                    syncWorkspaceFolderState()
                }
                return
            }
            explicitTabScope = nil
        }

        let next: String
        if let resolvedGroup {
            let bKey = "tabgroup:" + resolvedGroup
            next = archive.activeScope(forBinding: bKey, ephemeral: ephemeral)
                ?? SafariTabGroupParser.deterministicScopeID(forGroupName: resolvedGroup)
            title = "标签页组：\(resolvedGroup)"
        } else if let tab = registry.activeTab {
            if let p = validPhysicalTab {
                if let pinnedScope = physicalTabScopes[p.compositeKey] {
                    next = pinnedScope
                } else {
                    // Legacy URL/index lineage is not authority to share a different
                    // physical tab. Only linkOpenedPhysicalTab may authorize sharing.
                    let candidate: String
                    if let identity = WebConversationIdentity.identify(tab.url) {
                        let bKey = "page:" + identity.pageKey
                        candidate = archive.activeScope(forBinding: bKey, ephemeral: ephemeral)
                            ?? WebConversationIdentity.deterministicScopeID(forPageKey: identity.pageKey)
                    } else {
                        candidate = model.scope(for: tab, allTabs: registry.tabs, nativeTabGroup: nil)
                    }
                    // Strictly isolate duplicate-URL tabs: if another live physical tab already holds `candidate`,
                    // assign this physical tab a brand-new conversation scope.
                    if physicalTabScopes.values.contains(candidate) {
                        next = UUID().uuidString
                    } else {
                        next = candidate
                    }
                    physicalTabScopes[p.compositeKey] = next
                }
            } else if let linked = model.resolveLinkedScope(for: tab) {
                next = linked
            } else if let identity = WebConversationIdentity.identify(tab.url) {
                let sameURL = registry.tabs.filter { $0.windowId == tab.windowId && $0.url == tab.url }
                if sameURL.count <= 1 {
                    let bKey = "page:" + identity.pageKey
                    next = archive.activeScope(forBinding: bKey, ephemeral: ephemeral)
                        ?? WebConversationIdentity.deterministicScopeID(forPageKey: identity.pageKey)
                } else {
                    next = model.scope(for: tab, allTabs: registry.tabs, nativeTabGroup: nil)
                }
            } else {
                next = model.scope(for: tab, allTabs: registry.tabs, nativeTabGroup: nil)
            }
            let displayTitle = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
            title = displayTitle.isEmpty ? (tab.host.isEmpty ? "当前网页" : tab.host) : displayTitle
        } else {
            next = archive.activeScope(forBinding: "standalone", ephemeral: ephemeral) ?? "standalone"
            title = "独立对话"
        }

        if let cont = autoContinuation {
            let activeURL = registry.activeTab?.url ?? ""
            if cont.scopeID != next || (!activeURL.isEmpty && !CompanionPrivacy.sameDocumentURL(cont.continuedURL, activeURL) && cont.continuedURL != activeURL) {
                autoContinuation = nil
            }
        }

        if next != scopeID {
            scopeID = next
            syncWorkspaceFolderState()
            onChange?(next)
        } else {
            syncWorkspaceFolderState()
        }
    }

    func selectHistoricalConversation(_ targetScopeID: String, registry: SafariTabRegistry) {
        guard ConversationArchive.isValidScopeKey(targetScopeID) else { return }
        explicitTabScope = nil
        isContextPinned = false
        pinnedOriginScopeID = nil
        autoContinuation = nil
        let ephemeral = isEphemeral()
        let record = archive.record(for: targetScopeID, ephemeral: ephemeral)
        let bKey = currentBindingKey(for: registry.activeTab, nativeTabGroup: activeNativeTabGroup)

        let matchesCurrentBinding: Bool
        if let group = activeNativeTabGroup, !group.isEmpty {
            matchesCurrentBinding = record?.nativeTabGroup == group
        } else if let url = registry.activeTab?.url, let currentID = WebConversationIdentity.identify(url) {
            matchesCurrentBinding = record?.pageKey == currentID.pageKey
        } else {
            matchesCurrentBinding = registry.activeTab == nil && record?.pageKey == nil && record?.nativeTabGroup == nil
        }

        if matchesCurrentBinding, let bKey {
            archive.setActiveScope(targetScopeID, forBinding: bKey, ephemeral: ephemeral)
            if let tab = registry.activeTab {
                model.bindPage(tab: tab, scopeID: targetScopeID)
            }
            if activeNativeTabGroup == nil, let p = activePhysicalTab, p.isValid {
                physicalTabScopes[p.compositeKey] = targetScopeID
            }
            manualSelection = nil
            isViewingHistoricalOverride = false
            updateTitleForCurrentContext(registry: registry)
        } else {
            let sig = tabSignature(for: registry.activeTab, nativeTabGroup: activeNativeTabGroup, physicalTab: activePhysicalTab)
            manualSelection = (targetScopeID, sig)
            isViewingHistoricalOverride = true
            title = record?.title ?? "历史对话"
        }

        if targetScopeID != scopeID {
            scopeID = targetScopeID
            syncWorkspaceFolderState()
            onChange?(targetScopeID)
        } else {
            syncWorkspaceFolderState()
        }
    }

    func returnToCurrentPage(registry: SafariTabRegistry) {
        manualSelection = nil
        explicitTabScope = nil
        isViewingHistoricalOverride = false
        isContextPinned = false
        pinnedOriginScopeID = nil
        autoContinuation = nil
        update(registry, nativeTabGroup: activeNativeTabGroup, physicalTab: activePhysicalTab)
    }

    /// Merges the active Safari webpage into the currently displayed conversation (e.g. a selected
    /// bookmark/history thread) and exits historical isolation so live page reading resumes immediately.
    func attachCurrentTabToDisplayedConversation(registry: SafariTabRegistry) {
        guard registry.activeTab != nil else { return }
        joinCurrentTab(to: scopeID, registry: registry)
    }

    /// Binds a restored historical conversation scope cleanly to a newly focused or reopened webpage tab
    /// so `TopicWorkspace.update` exits historical override and resumes that exact thread on the live page.
    func bindScopeToLiveTab(_ targetScopeID: String, tab: TrackedTabInfo?, url: String, recordTabGroup: String? = nil) {
        guard ConversationArchive.isValidScopeKey(targetScopeID) else { return }
        let ephemeral = isEphemeral()
        manualSelection = nil
        isViewingHistoricalOverride = false
        if let group = activeNativeTabGroup, !group.isEmpty {
            if recordTabGroup == group {
                archive.setActiveScope(targetScopeID, forBinding: "tabgroup:" + group, ephemeral: ephemeral)
                explicitTabScope = nil
            } else if let tab {
                let sig = tabSignature(for: tab, nativeTabGroup: group, physicalTab: activePhysicalTab)
                explicitTabScope = (targetScopeID, sig)
            }
        } else {
            if let identity = WebConversationIdentity.identify(url) {
                archive.setActiveScope(targetScopeID, forBinding: "page:" + identity.pageKey, ephemeral: ephemeral)
            }
            if let tab {
                model.bindPage(tab: tab, scopeID: targetScopeID)
                let sig = tabSignature(for: tab, nativeTabGroup: nil, physicalTab: activePhysicalTab)
                explicitTabScope = (targetScopeID, sig)
            } else {
                explicitTabScope = nil
            }
        }
    }

    @discardableResult
    func startNewConversation(registry: SafariTabRegistry, physicalTab: SafariPhysicalTabID? = nil) -> String {
        let ephemeral = isEphemeral()
        let newID = UUID().uuidString
        manualSelection = nil
        isViewingHistoricalOverride = false
        isContextPinned = false
        pinnedOriginScopeID = nil
        autoContinuation = nil
        let resolvedPhysical = (physicalTab?.isValid == true) ? physicalTab : activePhysicalTab
        let sig = tabSignature(for: registry.activeTab, nativeTabGroup: activeNativeTabGroup, physicalTab: resolvedPhysical)
        explicitTabScope = (newID, sig)
        if let bKey = currentBindingKey(for: registry.activeTab, nativeTabGroup: activeNativeTabGroup) {
            archive.setActiveScope(newID, forBinding: bKey, ephemeral: ephemeral)
        }
        if let tab = registry.activeTab {
            model.bindPage(tab: tab, scopeID: newID)
        }
        if activeNativeTabGroup == nil, let p = resolvedPhysical, p.isValid {
            physicalTabScopes[p.compositeKey] = newID
        }
        updateTitleForCurrentContext(registry: registry)
        scopeID = newID
        syncWorkspaceFolderState()
        onChange?(newID)
        return newID
    }

    /// Computes and binds the replacement scope after deleting `deletedID`, without triggering `onChange`
    /// so `PiRpcClient.deleteConversation` can delete-then-switch atomically without resurrecting the deleted archive.
    func prepareReplacementAfterDeleting(_ deletedID: String, registry: SafariTabRegistry) -> String {
        let ephemeral = isEphemeral()
        model.forgetScope(deletedID)
        physicalTabScopes = physicalTabScopes.filter { $0.value != deletedID }
        if manualSelection?.scopeID == deletedID {
            manualSelection = nil
            isViewingHistoricalOverride = false
        }
        if pinnedOriginScopeID == deletedID {
            isContextPinned = false
            pinnedOriginScopeID = nil
        }
        if autoContinuation?.scopeID == deletedID {
            autoContinuation = nil
        }
        if explicitTabScope?.scopeID == deletedID {
            explicitTabScope = nil
        }

        let replacement: String
        let sig = tabSignature(for: registry.activeTab, nativeTabGroup: activeNativeTabGroup, physicalTab: activePhysicalTab)
        if let bKey = currentBindingKey(for: registry.activeTab, nativeTabGroup: activeNativeTabGroup) {
            if let existing = archive.nextConversation(forBinding: bKey, excluding: deletedID, ephemeral: ephemeral) {
                replacement = existing
            } else {
                replacement = UUID().uuidString
                explicitTabScope = (replacement, sig)
            }
            archive.setActiveScope(replacement, forBinding: bKey, ephemeral: ephemeral)
        } else {
            replacement = UUID().uuidString
            explicitTabScope = (replacement, sig)
        }

        if let tab = registry.activeTab {
            model.bindPage(tab: tab, scopeID: replacement)
        }
        if activeNativeTabGroup == nil, let p = activePhysicalTab, p.isValid {
            physicalTabScopes[p.compositeKey] = replacement
        }
        updateTitleForCurrentContext(registry: registry)
        scopeID = replacement
        syncWorkspaceFolderState()
        return replacement
    }

    func bindWorkspaceFolder(_ url: URL, registry: SafariTabRegistry) throws {
        let validRoot = try WorkspacePathPolicy.validateWorkspaceRoot(url.path).get()
        let targetScope = scopeID
        let ephemeral = isEphemeral()
        try archive.setWorkspaceFolder(validRoot.path, for: targetScope, ephemeral: ephemeral)
        if let tab = registry.activeTab, activeNativeTabGroup == nil {
            if let key = WebConversationIdentity.identify(tab.url)?.pageKey {
                archive.recordLinkedPageKey(key, for: targetScope, ephemeral: ephemeral)
            }
            model.bindPage(tab: tab, scopeID: targetScope)
        }
        workspaceFolderPath = validRoot.path
        onWorkspaceFolderChange?(targetScope, validRoot.path)
    }

    func clearWorkspaceFolder() {
        let targetScope = scopeID
        try? archive.setWorkspaceFolder(nil, for: targetScope, ephemeral: isEphemeral())
        workspaceFolderPath = nil
        onWorkspaceFolderChange?(targetScope, nil)
    }

    func joinCurrentTab(to targetScopeID: String, registry: SafariTabRegistry) {
        guard ConversationArchive.isValidScopeKey(targetScopeID) else { return }
        let ephemeral = isEphemeral()
        manualSelection = nil
        isViewingHistoricalOverride = false
        isContextPinned = false
        pinnedOriginScopeID = nil
        autoContinuation = nil
        explicitTabScope = nil

        if let tab = registry.activeTab, activeNativeTabGroup == nil {
            model.bindPage(tab: tab, scopeID: targetScopeID)
            if let key = WebConversationIdentity.identify(tab.url)?.pageKey {
                archive.recordLinkedPageKey(key, for: targetScopeID, ephemeral: ephemeral)
            }
            if let p = activePhysicalTab, p.isValid {
                physicalTabScopes[p.compositeKey] = targetScopeID
            }
            let sig = tabSignature(for: tab, nativeTabGroup: nil, physicalTab: activePhysicalTab)
            explicitTabScope = (targetScopeID, sig)
        }
        if let rec = archive.record(for: targetScopeID, ephemeral: ephemeral), !rec.title.isEmpty {
            title = rec.title
        } else {
            updateTitleForCurrentContext(registry: registry)
        }
        if targetScopeID != scopeID {
            scopeID = targetScopeID
            syncWorkspaceFolderState()
            onChange?(targetScopeID)
        } else {
            syncWorkspaceFolderState()
        }
    }

    func splitCurrentTabIntoNewConversation(registry: SafariTabRegistry) {
        autoContinuation = nil
        isContextPinned = false
        pinnedOriginScopeID = nil
        if activeNativeTabGroup == nil && registry.activeTab != nil {
            detachCurrentTabFromWorkspace(registry: registry)
        } else {
            startNewConversation(registry: registry)
        }
    }

    func detachCurrentTabFromWorkspace(registry: SafariTabRegistry) {
        guard activeNativeTabGroup == nil, let tab = registry.activeTab else { return }
        let ephemeral = isEphemeral()
        let priorScope = scopeID
        if let key = WebConversationIdentity.identify(tab.url)?.pageKey {
            archive.removeLinkedPageKey(key, for: priorScope, ephemeral: ephemeral)
        }
        model.unlinkPage(tab: tab)
        let freshID = UUID().uuidString
        manualSelection = nil
        isViewingHistoricalOverride = false
        isContextPinned = false
        pinnedOriginScopeID = nil
        autoContinuation = nil
        let sig = tabSignature(for: tab, nativeTabGroup: nil, physicalTab: activePhysicalTab)
        explicitTabScope = (freshID, sig)
        model.bindPage(tab: tab, scopeID: freshID)
        if let p = activePhysicalTab, p.isValid {
            physicalTabScopes[p.compositeKey] = freshID
        }
        if let key = WebConversationIdentity.identify(tab.url)?.pageKey {
            archive.setActiveScope(freshID, forBinding: "page:" + key, ephemeral: ephemeral)
        }
        updateTitleForCurrentContext(registry: registry)
        scopeID = freshID
        syncWorkspaceFolderState()
        onChange?(freshID)
    }

    func recentWorkspaceScopes(limit: Int = 6) -> [ConversationRecord] {
        archive.recentWorkspaceRecords(ephemeral: isEphemeral(), limit: limit)
    }

    func linkedTabCount(in registry: SafariTabRegistry) -> Int {
        if activeNativeTabGroup != nil {
            guard let active = registry.activeTab else { return 0 }
            return registry.tabs.filter { $0.windowId == active.windowId }.count
        }
        return model.linkedMemberCount(of: scopeID, in: registry.tabs)
    }

    private func updateTitleForCurrentContext(registry: SafariTabRegistry) {
        if let group = activeNativeTabGroup {
            title = "标签页组：\(group)"
        } else if let tab = registry.activeTab {
            let displayTitle = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
            title = displayTitle.isEmpty ? (tab.host.isEmpty ? "当前网页" : tab.host) : displayTitle
        } else {
            title = "独立对话"
        }
    }

    func forgetScope(_ id: String) {
        model.forgetScope(id)
        physicalTabScopes = physicalTabScopes.filter { $0.value != id }
    }

    func topic(for tab: TrackedTabInfo) -> ConversationTopic? { model.topic(for: tab) }
    func rename(id: String, name: String, registry: SafariTabRegistry) {
        model.rename(id: id, name: name)
        update(registry, nativeTabGroup: activeNativeTabGroup)
    }
    func bind(id: String, window: Int, registry: SafariTabRegistry) {
        model.bind(id: id, windowID: window)
        update(registry, nativeTabGroup: activeNativeTabGroup)
    }

    @discardableResult func create(name: String, window: Int?, registry: SafariTabRegistry) -> ConversationTopic {
        let id = UUID(uuidString: scopeID) == nil ? UUID().uuidString : scopeID
        if model.topics.contains(where: { $0.id == id }) {
            if let window { model.bind(id: id, windowID: window) }
            model.rename(id: id, name: name)
            update(registry, nativeTabGroup: activeNativeTabGroup)
            return model.topics.first { $0.id == id }!
        }
        let result = model.create(id: id, name: name, windowID: window)
        update(registry, nativeTabGroup: activeNativeTabGroup)
        return result
    }

    func linkOpenedTab(
        sourceTab: TrackedTabInfo?,
        sourceScope: String,
        openedWindowID: Int,
        openedTabIndex: Int,
        openedURL: String,
        name: String? = nil,
        registry: SafariTabRegistry,
        continuationKind: TabContextContinuationKind? = nil
    ) {
        model.linkOpenedTab(
            sourceTab: sourceTab,
            sourceScope: sourceScope,
            openedWindowID: openedWindowID,
            openedTabIndex: openedTabIndex,
            openedURL: openedURL,
            name: name
        )
        let validScope = UUID(uuidString: sourceScope) != nil ? sourceScope : model.topics.last?.id
        if let validScope {
            let ephemeral = isEphemeral()
            if let sourceURL = sourceTab?.url, let key = WebConversationIdentity.identify(sourceURL)?.pageKey {
                archive.recordLinkedPageKey(key, for: validScope, ephemeral: ephemeral)
            }
            if let openedKey = WebConversationIdentity.identify(openedURL)?.pageKey {
                archive.recordLinkedPageKey(openedKey, for: validScope, ephemeral: ephemeral)
            }
            if let continuationKind, let sourceTab {
                let fromTitle = sourceTab.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let fromHost = sourceTab.host.isEmpty ? (URL(string: sourceTab.url)?.host?.lowercased() ?? "") : sourceTab.host
                autoContinuation = AutoContinuationNotice(
                    scopeID: validScope,
                    fromTitle: fromTitle.isEmpty ? fromHost : fromTitle,
                    fromHost: fromHost,
                    continuedURL: openedURL,
                    kind: continuationKind
                )
            }
        }
        update(registry, nativeTabGroup: activeNativeTabGroup)
    }

    func contextTabs(_ registry: SafariTabRegistry) -> [TrackedTabInfo] {
        guard let tab = registry.activeTab else { return [] }
        if activeNativeTabGroup != nil {
            // Safari's AppleEvents window.tabs() returns the tabs currently in that window's active Tab Group.
            return registry.tabs.filter { $0.windowId == tab.windowId }
        }
        if isContextPinned {
            var combined: [TrackedTabInfo] = [tab]
            for member in model.members(of: scopeID, in: registry.tabs) where member.id != tab.id {
                combined.append(member)
            }
            return combined
        }
        if let group = model.topic(for: tab) {
            let members = model.members(of: group.id, in: registry.tabs)
            if !members.isEmpty { return members }
        }
        return [tab]
    }
}
