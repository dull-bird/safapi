import Foundation

/// Finite local readiness checks, not retries of permission/provider/unknown failures.
public struct PageSettlingBudget: Sendable {
    public private(set) var checks = 0
    public private(set) var nextCheck: Date?
    private var started: Date?
    public init() {}
    @discardableResult public mutating func wait(now: Date = Date()) -> Bool {
        if started == nil { started = now }
        checks += 1
        guard checks <= 3, now.timeIntervalSince(started!) < 15 else { nextCheck = nil; return false }
        nextCheck = now.addingTimeInterval(pow(2, Double(checks - 1)))
        return true
    }
    public func delay(now: Date = Date()) -> TimeInterval? { nextCheck.map { max(0, $0.timeIntervalSince(now)) } }
    public mutating func clearPending() { nextCheck = nil }
}
