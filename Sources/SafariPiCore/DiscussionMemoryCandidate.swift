import Foundation

/// A completed answer may be remembered only for its own originating request.
public struct DiscussionMemoryCandidate: Sendable {
    public let url: String
    public let scope: String
    public let question: String
    public let startedAt: Date
    public let title: String
    public init(url: String, scope: String, question: String, startedAt: Date = Date(), title: String = "") {
        self.url = url; self.scope = scope; self.question = question; self.startedAt = startedAt; self.title = title
    }
    public func completedAnswer(in transcript: PiChatTranscript, currentScope: String) -> String? {
        guard currentScope == scope,
              let answer = transcript.entries.last(where: { $0.role == .assistant }), answer.timestamp >= startedAt,
              answer.preparationID == nil, !answer.isStreaming, answer.stopReason == "stop", answer.errorMessage == nil, !answer.plainText.isEmpty else { return nil }
        return answer.plainText
    }
}
