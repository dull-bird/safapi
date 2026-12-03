import SafariPiCore

@MainActor enum ScopedAttachmentCapture {
    static func run(origin: ConversationOrigin, current: @escaping @MainActor () -> ConversationOrigin?,
                    operation: @escaping @MainActor () async throws -> SafariContextAttachment) async throws -> SafariContextAttachment? {
        guard !Task.isCancelled, current() == origin else { return nil }
        let attachment = try await operation()
        guard !Task.isCancelled, current() == origin else { return nil }
        return attachment
    }
}
