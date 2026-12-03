import Testing
@testable import SafariPiApp

@MainActor struct SafariWindowInteractionTests {
    private func select(locked: String? = nil, focused: String? = nil, main: String? = nil,
                        previous: String? = nil, windows: [String] = ["A", "B"],
                        minimized: Set<String> = [], invalid: Set<String> = []) -> String? {
        SafariWindowInteraction.select(locked: locked, focused: focused, main: main, previous: previous,
            windows: windows, isValid: { !invalid.contains($0) }, isMinimized: { minimized.contains($0) })
    }

    @Test func onePanelFollowsFocusedSafariWindowInBothDirections() {
        #expect(select(focused: "A", main: "B") == "A")
        #expect(select(focused: "B", main: "A", previous: "A") == "B")
        #expect(select(focused: "A", main: "B", previous: "B") == "A")
    }

    @Test func manualLockWinsAndClosedLockDoesNotCaptureAnotherWindow() {
        #expect(select(locked: "A", focused: "B", minimized: ["A"]) == "A")
        #expect(select(locked: "temporarily absent", focused: "B") == nil)
        // Confirmed destruction is handled by the native caller clearing the lock,
        // not by this selector guessing that a missing list entry was destroyed.
        #expect(select(locked: nil, focused: "B") == "B")
        #expect(select(locked: "A", focused: "B", invalid: ["A"]) == nil)
    }

    @Test func minimizedOrStaleFocusDoesNotHideAnAvailableBrowserWindow() {
        #expect(select(focused: "A", main: "B", minimized: ["A"]) == "B")
        #expect(select(focused: "closed", main: "B") == "B")
        #expect(select(focused: "dialog", main: "B", invalid: ["dialog"]) == "B")
        #expect(select(focused: "A", main: "A", previous: "B", minimized: ["A"]) == "B")
        #expect(select(focused: "A", main: "A", minimized: ["A"]) == "A")
    }

    @Test func keepLastLiveWindowWhenSafariTemporarilyHasNoFocusedWindow() {
        #expect(select(previous: "B") == "B")
        #expect(select(previous: "closed") == nil)
        #expect(select() == nil)
        #expect(select(focused: "closed", main: "closed", previous: "closed", windows: []) == nil)
        #expect(select(focused: "A", previous: "B", minimized: ["A", "B"]) == "B")
    }

    @Test func raiseTouchesOnlyCapturedLiveWindowAndNeverFallsBack() {
        var windows = ["A", "B"], prepared: [String] = [], raised: [String] = []
        func run(_ target: String?, permission: Bool = true, removeDuringPrepare: Bool = false,
                 accepted: Bool = true, valid: Bool = true) -> Bool {
            SafariWindowInteraction.raise(target, hasPermission: { permission }, windows: { windows },
                isValid: { _ in valid }, prepare: {
                    prepared.append($0)
                    if removeDuringPrepare { windows.removeAll { $0 == target } }
                    return true
                }, perform: { raised.append($0); return accepted })
        }
        #expect(!run("B", permission: false))
        #expect(!run(nil))
        #expect(!run("closed"))
        #expect(!run("B", valid: false))
        #expect(prepared.isEmpty && raised.isEmpty)
        #expect(!run("B", removeDuringPrepare: true))
        #expect(prepared == ["B"] && raised.isEmpty)
        windows = ["A", "B"]; prepared = []
        #expect(!run("B", accepted: false))
        #expect(prepared == ["B"] && raised == ["B"])
        #expect(run("A"))
        #expect(raised == ["B", "A"])
    }
}
