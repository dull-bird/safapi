import Foundation
import SafariPiCore

/// History UI orchestration, separate from archive expiry. No native/browser calls other than the bound backend.
@MainActor enum HistoryDeletionCoordinator {
    @discardableResult static func delete(
        id: String, workspace: TopicWorkspace, backend: PiRpcClient, registry: () -> SafariTabRegistry,
        onReplacement: (String) -> Void
    ) async -> Bool {
        // Do not mutate workspace/companion or forget bindings before a verified deletion.
        // A failed Stop preserves both the archive and the latest user's selection.
        guard await backend.deleteConversation(id: id) else {
            if backend.displayedConversationScope != workspace.scopeID { backend.requestConversation(workspace.scopeID) }
            return false
        }
        workspace.forgetScope(id)
        if workspace.scopeID == id {
            let next = workspace.prepareReplacementAfterDeleting(id, registry: registry())
            onReplacement(next)
            backend.requestConversation(next)
        } else if backend.displayedConversationScope != workspace.scopeID {
            backend.requestConversation(workspace.scopeID)
        }
        return true
    }
}
