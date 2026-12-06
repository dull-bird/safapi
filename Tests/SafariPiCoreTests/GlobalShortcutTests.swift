import Foundation
import Testing
@testable import SafariPiCore

struct GlobalShortcutTests {
    @Test func defaultToggleIsOptionShiftP() {
        let shortcut = GlobalShortcut.defaultToggle
        #expect(shortcut.keyCode == 35)
        #expect(shortcut.carbonModifiers == (GlobalShortcut.optionModifier | GlobalShortcut.shiftModifier))
        #expect(shortcut.isValid)
        #expect(shortcut.displayString == "⌥⇧P")
    }

    @Test func validatesCombinationsAndFormatsAppleModifierOrder() {
        let ctrlOptSpace = GlobalShortcut(
            keyCode: 49,
            carbonModifiers: GlobalShortcut.controlModifier | GlobalShortcut.optionModifier
        )
        #expect(ctrlOptSpace.isValid)
        #expect(ctrlOptSpace.displayString == "⌃⌥Space")

        let cmdShiftK = GlobalShortcut(
            keyCode: 40,
            carbonModifiers: GlobalShortcut.cmdModifier | GlobalShortcut.shiftModifier
        )
        #expect(cmdShiftK.isValid)
        #expect(cmdShiftK.displayString == "⇧⌘K")

        let allModsOne = GlobalShortcut(
            keyCode: 18,
            carbonModifiers: GlobalShortcut.cmdModifier | GlobalShortcut.shiftModifier | GlobalShortcut.optionModifier | GlobalShortcut.controlModifier
        )
        #expect(allModsOne.isValid)
        #expect(allModsOne.displayString == "⌃⌥⇧⌘1")
    }

    @Test func rejectsBareShiftOnlyModifiersEscapeAndCmdReservedShortcuts() {
        // Bare key & Shift-only key
        #expect(!GlobalShortcut(keyCode: 35, carbonModifiers: 0).isValid)
        #expect(!GlobalShortcut(keyCode: 35, carbonModifiers: GlobalShortcut.shiftModifier).isValid)

        // Modifier-only keyCodes & Escape
        #expect(!GlobalShortcut(keyCode: 55, carbonModifiers: GlobalShortcut.cmdModifier).isValid)
        #expect(!GlobalShortcut(keyCode: 58, carbonModifiers: GlobalShortcut.optionModifier).isValid)
        #expect(!GlobalShortcut(keyCode: 53, carbonModifiers: GlobalShortcut.cmdModifier).isValid)

        // Cmd-only reserved system shortcuts
        for code: UInt32 in [12, 13, 4, 46, 8, 9, 7, 0, 6, 48, 49] {
            #expect(!GlobalShortcut(keyCode: code, carbonModifiers: GlobalShortcut.cmdModifier).isValid)
        }

        // Cmd+Shift+Q or Cmd+Option+W are allowed (not Cmd-only)
        #expect(GlobalShortcut(keyCode: 12, carbonModifiers: GlobalShortcut.cmdModifier | GlobalShortcut.shiftModifier).isValid)
        #expect(GlobalShortcut(keyCode: 13, carbonModifiers: GlobalShortcut.cmdModifier | GlobalShortcut.optionModifier).isValid)
    }

    @Test func codableRoundTripPreservesShortcut() throws {
        let original = GlobalShortcut(
            keyCode: 40,
            carbonModifiers: GlobalShortcut.controlModifier | GlobalShortcut.cmdModifier
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(GlobalShortcut.self, from: data)
        #expect(decoded == original)
        #expect(decoded.displayString == "⌃⌘K")
    }
}
