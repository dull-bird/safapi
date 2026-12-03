import Foundation

/// A scope name alone cannot distinguish A→B→A or a new conversation in the same scope.
public struct ConversationOrigin: Equatable, Sendable {
    public let scope: String
    public let generation: UUID
    public init(scope: String, generation: UUID) { self.scope = scope; self.generation = generation }
}
