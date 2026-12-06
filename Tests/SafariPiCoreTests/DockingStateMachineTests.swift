import Testing
@testable import SafariPiCore

struct DockingStateMachineTests {
    private func makeInput(
        isPanelEnabled: Bool = true,
        autoAttach: Bool = true,
        isPinned: Bool = false,
        frontmost: FrontmostApp = .safari,
        isSafariRunning: Bool = true,
        isSafariHidden: Bool = false,
        hasWindow: Bool = true,
        isMinimized: Bool = false,
        mode: DockPlacementMode = .shrunkSafariSideBySide,
        allowStandaloneWithoutSafariWindow: Bool = true
    ) -> DockingStateInput {
        DockingStateInput(
            isPanelEnabled: isPanelEnabled,
            autoAttachWhenSafariActivates: autoAttach,
            isPinnedOnTop: isPinned,
            frontmostApp: frontmost,
            isSafariRunning: isSafariRunning,
            isSafariHidden: isSafariHidden,
            hasTrackedSafariWindow: hasWindow,
            isTrackedWindowMinimized: isMinimized,
            placementMode: mode,
            allowStandaloneWithoutSafariWindow: allowStandaloneWithoutSafariWindow
        )
    }

    @Test func explicitStandalonePanelSurvivesMissingAccessibilityAndActivationHandoff() {
        for front: FrontmostApp in [.safari, .safariPi, .other] {
            let result = DockingStateMachine.evaluate(makeInput(frontmost: front, hasWindow: false))
            #expect(result.isVisible)
        }
        let disabled = DockingStateMachine.evaluate(makeInput(isPanelEnabled: false, frontmost: .other, hasWindow: false))
        #expect(!disabled.isVisible)
    }

    @Test func clickingAutoAttachedPanelKeepsEnabledPanelVisible() {
        let result = DockingStateMachine.evaluate(makeInput(frontmost: .safariPi, isSafariHidden: true, mode: .fullScreenOverlay))
        #expect(result.isVisible)
        #expect(result.orderAction == .makeKeyAndFront)
    }

    @Test func normalSideBySideOrdersAboveSafariWhenSafariActive() {
        let res = DockingStateMachine.evaluate(makeInput(frontmost: .safari, mode: .shrunkSafariSideBySide))
        #expect(res == PanelPresentation(isVisible: true, windowLevel: .normal, orderAction: .orderAboveSafari))
    }

    @Test func switchingToOtherAppDoesNotFloatOverOtherAppInNormalMode() {
        let res = DockingStateMachine.evaluate(makeInput(frontmost: .other, mode: .shrunkSafariSideBySide))
        #expect(res == PanelPresentation(isVisible: true, windowLevel: .normal, orderAction: .none))
    }

    @Test func switchingToOtherAppHidesFullScreenOverlay() {
        let res = DockingStateMachine.evaluate(makeInput(frontmost: .other, mode: .fullScreenOverlay))
        #expect(res == PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut))
    }

    @Test func pinnedPanelStaysFloatingOverOtherApps() {
        let res = DockingStateMachine.evaluate(makeInput(isPinned: true, frontmost: .other, mode: .sideBySide))
        #expect(res == PanelPresentation(isVisible: true, windowLevel: .floating, orderAction: .orderAboveSafari))
    }

    @Test func hiddenOrMinimizedSafariHidesPanel() {
        let hidden = DockingStateMachine.evaluate(makeInput(frontmost: .other, isSafariHidden: true))
        #expect(hidden.isVisible == false)
        #expect(hidden.orderAction == .orderOut)

        let minimized = DockingStateMachine.evaluate(makeInput(frontmost: .safari, isMinimized: true))
        #expect(minimized.isVisible == false)
        #expect(minimized.orderAction == .orderOut)
    }

    @Test func disabledPanelAutoAttachesOnlyWhenAutoAttachEnabledAndSafariFrontmost() {
        let withAuto = DockingStateMachine.evaluate(makeInput(isPanelEnabled: false, autoAttach: true, frontmost: .safari))
        #expect(withAuto.isVisible == true)
        #expect(withAuto.orderAction == .orderAboveSafari)

        let withoutAuto = DockingStateMachine.evaluate(makeInput(isPanelEnabled: false, autoAttach: false, frontmost: .safari))
        #expect(withoutAuto.isVisible == false)
        #expect(withoutAuto.orderAction == .orderOut)
    }

    @Test func closingLastSafariWindowHidesDockedPanelEvenWhenSafariPiIsFrontmost() {
        let closed = DockingStateMachine.evaluate(
            makeInput(
                isPanelEnabled: true,
                frontmost: .safariPi,
                isSafariRunning: true,
                hasWindow: false,
                allowStandaloneWithoutSafariWindow: false
            )
        )
        #expect(closed == PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut))
    }

    @Test func quittingSafariHidesDockedPanelEvenWhenSafariPiBecomesFrontmost() {
        let quit = DockingStateMachine.evaluate(
            makeInput(
                isPanelEnabled: true,
                frontmost: .safariPi,
                isSafariRunning: false,
                hasWindow: false,
                allowStandaloneWithoutSafariWindow: false
            )
        )
        #expect(quit == PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut))
    }

    @Test func reopeningSafariWindowShowsDockedPanelAgain() {
        let hiddenAfterClose = DockingStateMachine.evaluate(
            makeInput(
                isPanelEnabled: true,
                frontmost: .other,
                isSafariRunning: true,
                hasWindow: false,
                allowStandaloneWithoutSafariWindow: false
            )
        )
        #expect(!hiddenAfterClose.isVisible)

        let reopened = DockingStateMachine.evaluate(
            makeInput(
                isPanelEnabled: true,
                frontmost: .safari,
                isSafariRunning: true,
                hasWindow: true,
                allowStandaloneWithoutSafariWindow: false
            )
        )
        #expect(reopened == PanelPresentation(isVisible: true, windowLevel: .normal, orderAction: .orderAboveSafari))
    }

    @Test func pinnedPanelStaysVisibleWhenSafariCloses() {
        let pinned = DockingStateMachine.evaluate(
            makeInput(
                isPanelEnabled: true,
                isPinned: true,
                frontmost: .safariPi,
                isSafariRunning: false,
                hasWindow: false,
                allowStandaloneWithoutSafariWindow: false
            )
        )
        #expect(pinned == PanelPresentation(isVisible: true, windowLevel: .floating, orderAction: .makeKeyAndFront))
    }
}
