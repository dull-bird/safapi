import Foundation

/// Native admission/terminal state is independent of RPC acknowledgement timing.
/// Old notifications and old deadlines can never settle a newer preparation.
public struct PreparationLifecycle: Sendable {
    public enum Phase: String, Sendable { case idle, running, ready, failed, cancelled, timedOut }
    public private(set) var phase: Phase = .idle
    public private(set) var nonce: String?
    public private(set) var deadline: Date?
    public init() {}
    @discardableResult public mutating func begin(_ nonce: String, now: Date = Date()) -> Bool {
        guard self.nonce == nil else { return false }
        self.nonce = nonce; deadline = now.addingTimeInterval(30); phase = .running
        return true
    }
    @discardableResult public mutating func finish(_ nonce: String, as phase: Phase) -> Bool {
        guard self.nonce == nonce, phase != .idle, phase != .running else { return false }
        self.nonce = nil; deadline = nil; self.phase = phase
        return true
    }
    @discardableResult public mutating func expire(_ nonce: String, now: Date = Date()) -> Bool {
        guard let deadline, now >= deadline else { return false }
        return finish(nonce, as: .timedOut)
    }
}
