import Foundation

public struct GlobalShortcut: Codable, Equatable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32

    public static let cmdModifier: UInt32 = 256
    public static let shiftModifier: UInt32 = 512
    public static let optionModifier: UInt32 = 2048
    public static let controlModifier: UInt32 = 4096

    private static let supportedModifierMask: UInt32 = cmdModifier | shiftModifier | optionModifier | controlModifier

    /// Option + Shift + P
    public static let defaultToggle = GlobalShortcut(keyCode: 35, carbonModifiers: optionModifier | shiftModifier)

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public var hasSupportedModifiers: Bool {
        (carbonModifiers & (Self.cmdModifier | Self.optionModifier | Self.controlModifier)) != 0
    }

    public var isReservedSystemShortcut: Bool {
        if (54...63).contains(keyCode) || keyCode == 53 {
            return true
        }
        let mods = carbonModifiers & Self.supportedModifierMask
        if mods == Self.cmdModifier {
            // Q, W, H, M, C, V, X, A, Z, Tab, Space
            let reservedCmdOnlyKeys: Set<UInt32> = [12, 13, 4, 46, 8, 9, 7, 0, 6, 48, 49]
            if reservedCmdOnlyKeys.contains(keyCode) {
                return true
            }
        }
        return false
    }

    public var keyLabel: String? {
        Self.keyLabels[keyCode]
    }

    public var isValid: Bool {
        (carbonModifiers & ~Self.supportedModifierMask) == 0
            && hasSupportedModifiers
            && !isReservedSystemShortcut
            && keyLabel != nil
    }

    public var displayString: String {
        var result = ""
        if (carbonModifiers & Self.controlModifier) != 0 { result += "⌃" }
        if (carbonModifiers & Self.optionModifier) != 0 { result += "⌥" }
        if (carbonModifiers & Self.shiftModifier) != 0 { result += "⇧" }
        if (carbonModifiers & Self.cmdModifier) != 0 { result += "⌘" }
        result += keyLabel ?? ""
        return result
    }

    private static let keyLabels: [UInt32: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H",
        34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P",
        12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X",
        16: "Y", 6: "Z",
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8",
        25: "9", 29: "0",
        27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'",
        43: ",", 47: ".", 44: "/", 50: "`",
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
}
