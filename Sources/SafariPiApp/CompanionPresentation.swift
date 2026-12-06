import Combine
import Foundation
import SafariPiCore

/// Shared only by this panel's body and titlebar. Not a backend conversation or persistent store.
@MainActor final class CompanionPresentation: ObservableObject {
    @Published var stagedAttachments: [SafariContextAttachment] = []
    @Published private(set) var deferredScopeAttachments: [String: [SafariContextAttachment]] = [:]
    @Published var showsTabs = false
    @Published var showsSettings = false
    @Published var canStartNewConversation = true
    @Published private(set) var composerFocusNonce = UUID()
    func requestComposerFocus() { composerFocusNonce = UUID() }
    func openTabs() { showsSettings = false; showsTabs = true }
    func toggleTabs() { showsSettings = false; showsTabs.toggle() }
    func toggleSettings() { showsTabs = false; showsSettings.toggle() }
    func closePopovers() { showsTabs = false; showsSettings = false }
    func stage(_ attachment: SafariContextAttachment) {
        if case .workspaceTabs = attachment { stagedAttachments.removeAll { if case .workspaceTabs = $0 { return true }; return false } }
        if let index = stagedAttachments.firstIndex(where: { $0.id == attachment.id }) { stagedAttachments[index] = attachment }
        else { stagedAttachments.append(attachment) }
    }
    @discardableResult
    func stage(_ attachment: SafariContextAttachment, forScope targetScope: String?, currentScope: String) -> Bool {
        // A missing origin is not authority to add a background quote to the current draft.
        guard let targetScope, !targetScope.isEmpty else { return false }
        guard targetScope != currentScope else {
            stage(attachment)
            return true
        }
        var bucket = deferredScopeAttachments[targetScope] ?? []
        if case .workspaceTabs = attachment {
            bucket.removeAll { if case .workspaceTabs = $0 { return true }; return false }
        }
        if let index = bucket.firstIndex(where: { $0.id == attachment.id }) {
            bucket[index] = attachment
        } else {
            bucket.append(attachment)
            if bucket.count > 16 { bucket.removeFirst(bucket.count - 16) }
        }
        deferredScopeAttachments[targetScope] = bucket
        return true
    }
    func takeDeferredAttachments(forScope scope: String) -> [SafariContextAttachment] {
        deferredScopeAttachments.removeValue(forKey: scope) ?? []
    }
}
