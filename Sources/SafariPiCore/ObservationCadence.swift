import Foundation

/// A pure, testable budget for automatic reads. Explicit user/tool requests bypass it.
public enum ObservationCadence {
    public static func activeInterval(idle: Bool, lowPower: Bool) -> TimeInterval {
        idle || lowPower ? 30 : 5
    }
    public static func workspaceInterval(idle: Bool, lowPower: Bool) -> TimeInterval {
        idle || lowPower ? 120 : 60
    }
    public static func mayRead(running: Bool, hidden: Bool, minimized: Bool, foreground: Bool, enabled: Bool, blocked: Bool) -> Bool {
        running && !hidden && !minimized && foreground && enabled && !blocked
    }
}
