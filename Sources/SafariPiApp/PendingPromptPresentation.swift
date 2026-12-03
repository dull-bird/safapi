import Foundation
import SafariPiCore

/// A local preview only: never store this projected transcript in the session or archive.
struct PendingPromptPresentation {
    enum Stage {
        case preparing, sending

        var label: String {
            switch self {
            case .preparing: return "正在整理页面信息…"
            case .sending: return "正在发送…"
            }
        }
    }

    let id = UUID().uuidString
    let timestamp = Date()
    let origin: ConversationOrigin
    let text: String
    let attachments: [SafariContextAttachment]
    var stage: Stage = .preparing

    var displayText: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "请结合附带的 Safari 上下文进行梳理或解答。" : trimmed
    }

    func project(_ transcript: PiChatTranscript, currentOrigin: ConversationOrigin?) -> PiChatTranscript {
        guard currentOrigin == origin, !transcript.entries.contains(where: { $0.id == id }) else { return transcript }
        var copy = transcript
        copy.appendLocalUserMessage(displayText: displayText, attachments: attachments.map(\.summary), id: id, timestamp: timestamp)
        return copy
    }

    func restoreDraftIfUnused(
        draft: inout String,
        attachments: inout [SafariContextAttachment],
        currentOrigin: ConversationOrigin?
    ) {
        guard currentOrigin == origin,
              draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              attachments.isEmpty else { return }
        draft = text
        attachments = self.attachments
    }

    /// Restores a cancelled, never-submitted preparation ONLY as editable RAM draft in its owning scope.
    /// A new generation may be bound on return; this is not send/archive/context authorization.
    func recoverUnsentDraft(scope: String, alreadySubmitted: Bool, draft: inout String, attachments: inout [SafariContextAttachment]) {
        guard scope == origin.scope, !alreadySubmitted else { return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = text }
        else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = text + "\n\n" + draft }
        let existing = Set(attachments.map(\.id))
        attachments = self.attachments.filter { !existing.contains($0.id) } + attachments
    }

    @MainActor
    func prepare<Context>(currentOrigin: () -> ConversationOrigin?, operation: () async -> Context) async -> Context? {
        // Let SwiftUI publish the cleared composer and synchronous preview before page-context collection starts.
        await Task.yield()
        guard !Task.isCancelled, currentOrigin() == origin else { return nil }
        let context = await operation()
        guard !Task.isCancelled, currentOrigin() == origin else { return nil }
        return context
    }
}
