import Foundation

/// Only the native manual-submission path begins a turn. Tool loops and status events do not.
public struct AnalysisTurnFence: Sendable {
    public private(set) var id: String?
    public private(set) var origin: ConversationOrigin?
    public struct Admission: Equatable, Sendable {
        public let nonce: String
        public let origin: ConversationOrigin
        public let turnID: String
    }
    private var pending: [String: Admission] = [:]
    public var pendingNonces: [String] { Array(pending.keys) }
    public init() {}
    @discardableResult public mutating func begin(origin: ConversationOrigin) -> String {
        pending.removeAll()
        let id = UUID().uuidString; self.id = id; self.origin = origin; return id
    }
    public func accepts(_ origin: ConversationOrigin?, turnID: String? = nil) -> Bool {
        guard id != nil, let origin, self.origin == origin else { return false }
        return turnID == nil || turnID == id
    }
    public mutating func captureAdmission(nonce: String, origin: ConversationOrigin?) -> Admission? {
        guard accepts(origin), let origin, let id, pending.isEmpty else { return nil }
        let stamp = Admission(nonce: nonce, origin: origin, turnID: id)
        pending[nonce] = stamp; return stamp
    }
    public mutating func admit(_ stamp: Admission, origin: ConversationOrigin?) -> Bool {
        guard pending[stamp.nonce] == stamp, accepts(origin, turnID: stamp.turnID), origin == stamp.origin else { return false }
        pending.removeValue(forKey: stamp.nonce); return true
    }
    public mutating func discardAdmission(nonce: String) { pending.removeValue(forKey: nonce) }
    public mutating func revokeAdmissions() { pending.removeAll() }
    public mutating func invalidate() { id = nil; origin = nil; pending.removeAll() }
}
