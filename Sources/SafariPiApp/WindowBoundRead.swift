import Foundation

/// A local request-admission fence, not persistent Safari tab/profile identity.
@MainActor
enum WindowBoundRead {
    static func perform<Stamp: Equatable, Value>(
        stamp: Stamp, current: () -> Stamp, operation: @MainActor () async throws -> Value
    ) async throws -> Value? {
        do {
            let value = try await operation()
            return current() == stamp ? value : nil
        } catch {
            guard current() == stamp else { return nil }
            throw error
        }
    }
}

/// Saved geometry belongs to an exact live native target, never a CG/frame guess.
/// Failed writes keep their record; callers may retry explicitly without retargeting.
struct SafariWindowFrameStore<Target: Equatable> {
    private(set) var entries: [(target: Target, frame: CGRect)] = []
    var isEmpty: Bool { entries.isEmpty }

    @discardableResult
    mutating func remember(_ frame: CGRect, for target: Target) -> Bool {
        if entries.contains(where: { $0.target == target }) { return true }
        guard entries.count < 64 else { return false }
        entries.append((target, frame))
        return true
    }

    mutating func discard(where isClosed: (Target) -> Bool) {
        entries.removeAll { isClosed($0.target) }
    }

    mutating func restore(apply: (Target, CGRect) -> Bool) {
        entries.removeAll { apply($0.target, $0.frame) }
    }
}
