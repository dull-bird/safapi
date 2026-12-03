import CoreGraphics
import Testing
@testable import SafariPiCore

struct DockingGeometryTests {
    let primaryDisplay = DisplayGeometry(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805) // 25pt menu bar + 70pt bottom dock
    )

    @Test func axAndAppKitRoundTripAcrossSingleAndMultiMonitor() {
        let primaryHeight: CGFloat = 900

        // Full visibleFrame on primary display
        let appKitPrimary = CGRect(x: 0, y: 70, width: 1440, height: 805)
        let axPrimary = DockingGeometry.appKitToAX(appKitPrimary, primaryScreenHeight: primaryHeight)
        #expect(axPrimary == CGRect(x: 0, y: 25, width: 1440, height: 805))
        #expect(DockingGeometry.axToAppKit(axPrimary, primaryScreenHeight: primaryHeight) == appKitPrimary)

        // Secondary monitor to the right, taller (2560x1440) top-aligned -> negative AppKit y
        let axSecondary = CGRect(x: 1440, y: 25, width: 1200, height: 1000)
        let appKitSecondary = DockingGeometry.axToAppKit(axSecondary, primaryScreenHeight: primaryHeight)
        #expect(appKitSecondary == CGRect(x: 1440, y: -125, width: 1200, height: 1000))
        #expect(DockingGeometry.appKitToAX(appKitSecondary, primaryScreenHeight: primaryHeight) == axSecondary)
    }

    @Test func rightSnapLeavesSafariUntouchedWhenSpaceExistsAndSplitMaximizeDisabled() {
        let safari = CGRect(x: 0, y: 70, width: 900, height: 805)
        let plan = DockingGeometry.computeLayout(
            safariFrame: safari,
            isFullScreen: false,
            displays: [primaryDisplay],
            config: DockingConfig(preferredPanelWidth: 390, gap: 0, autoShrinkSafari: true, autoSplitMaximize: false)
        )

        #expect(plan.mode == .sideBySide)
        #expect(plan.adjustedSafariFrame == nil)
        #expect(plan.panelFrame == CGRect(x: 900, y: 70, width: 390, height: 805))
    }

    @Test func splitMaximizeExpandsSmallSafariToFillDesktopWithoutOverlap() {
        let smallSafari = CGRect(x: 200, y: 200, width: 700, height: 500)
        let plan = DockingGeometry.computeLayout(
            safariFrame: smallSafari,
            isFullScreen: false,
            displays: [primaryDisplay],
            config: DockingConfig(edge: .right, preferredPanelWidth: 390, gap: 0, autoShrinkSafari: true, autoSplitMaximize: true)
        )

        #expect(plan.mode == .shrunkSafariSideBySide)
        #expect(plan.adjustedSafariFrame == CGRect(x: 0, y: 70, width: 1050, height: 805))
        #expect(plan.panelFrame == CGRect(x: 1050, y: 70, width: 390, height: 805))
        #expect(DockingGeometry.framesOverlap(plan.adjustedSafariFrame!, plan.panelFrame) == false)
    }

    @Test func framesOverlapDetectsCollisionAccurately() {
        let safari = CGRect(x: 0, y: 70, width: 1440, height: 805)
        let panel = CGRect(x: 1050, y: 70, width: 390, height: 805)
        let adjacentSafari = CGRect(x: 0, y: 70, width: 1050, height: 805)

        #expect(DockingGeometry.framesOverlap(safari, panel) == true)
        #expect(DockingGeometry.framesOverlap(adjacentSafari, panel) == false)
    }

    @Test func rightSnapAutoShrinksMaximizedSafari() {
        let safari = primaryDisplay.visibleFrame
        let plan = DockingGeometry.computeLayout(
            safariFrame: safari,
            isFullScreen: false,
            displays: [primaryDisplay],
            config: DockingConfig(preferredPanelWidth: 390, gap: 0, autoShrinkSafari: true)
        )

        #expect(plan.mode == .shrunkSafariSideBySide)
        #expect(plan.adjustedSafariFrame == CGRect(x: 0, y: 70, width: 1050, height: 805))
        #expect(plan.panelFrame == CGRect(x: 1050, y: 70, width: 390, height: 805))
    }

    @Test func rightSnapShiftsSafariLeftBeforeShrinkingWhenSplitMaximizeDisabled() {
        // 200pt free on left, 100pt free on right, panel wants 390pt -> overflow 290pt -> shift left 200pt, shrink 90pt
        let safari = CGRect(x: 200, y: 70, width: 1140, height: 805)
        let plan = DockingGeometry.computeLayout(
            safariFrame: safari,
            isFullScreen: false,
            displays: [primaryDisplay],
            config: DockingConfig(preferredPanelWidth: 390, gap: 0, autoShrinkSafari: true, autoSplitMaximize: false)
        )

        #expect(plan.mode == .shrunkSafariSideBySide)
        #expect(plan.adjustedSafariFrame == CGRect(x: 0, y: 70, width: 1050, height: 805))
        #expect(plan.panelFrame == CGRect(x: 1050, y: 70, width: 390, height: 805))
    }

    @Test func autoShrinkDisabledNeverModifiesSafari() {
        let safari = primaryDisplay.visibleFrame
        let plan = DockingGeometry.computeLayout(
            safariFrame: safari,
            isFullScreen: false,
            displays: [primaryDisplay],
            config: DockingConfig(preferredPanelWidth: 390, autoShrinkSafari: false)
        )

        #expect(plan.adjustedSafariFrame == nil)
        #expect(plan.mode == .narrowOverlay)
        #expect(plan.panelFrame.maxX == primaryDisplay.visibleFrame.maxX)
    }

    @Test func veryNarrowDisplayOverlaysWithoutCrushingSafari() {
        let narrowDisplay = DisplayGeometry(
            frame: CGRect(x: 0, y: 0, width: 760, height: 600),
            visibleFrame: CGRect(x: 0, y: 40, width: 760, height: 535)
        )
        let plan = DockingGeometry.computeLayout(
            safariFrame: narrowDisplay.visibleFrame,
            isFullScreen: false,
            displays: [narrowDisplay],
            config: DockingConfig(preferredPanelWidth: 360, minPanelWidth: 300, minSafariWidth: 540, autoShrinkSafari: true)
        )

        #expect(plan.adjustedSafariFrame == nil)
        #expect(plan.mode == .narrowOverlay)
        #expect(plan.panelFrame.maxX <= narrowDisplay.visibleFrame.maxX)
        #expect(plan.panelFrame.minX >= narrowDisplay.visibleFrame.minX)
    }

    @Test func nativeFullScreenFallsBackToOverlay() {
        let plan = DockingGeometry.computeLayout(
            safariFrame: primaryDisplay.frame,
            isFullScreen: true,
            displays: [primaryDisplay],
            config: DockingConfig(preferredPanelWidth: 390, autoShrinkSafari: true)
        )

        #expect(plan.mode == .fullScreenOverlay)
        #expect(plan.adjustedSafariFrame == nil)
        #expect(plan.panelFrame.maxX <= primaryDisplay.frame.maxX)
    }

    @Test func leftEdgeAutoShrinkPushesAndShrinksSafariRight() {
        let safari = primaryDisplay.visibleFrame
        let plan = DockingGeometry.computeLayout(
            safariFrame: safari,
            isFullScreen: false,
            displays: [primaryDisplay],
            config: DockingConfig(edge: .left, preferredPanelWidth: 390, gap: 0, autoShrinkSafari: true)
        )

        #expect(plan.mode == .shrunkSafariSideBySide)
        #expect(plan.panelFrame == CGRect(x: 0, y: 70, width: 390, height: 805))
        #expect(plan.adjustedSafariFrame == CGRect(x: 390, y: 70, width: 1050, height: 805))
    }

    @Test func multiMonitorPicksSecondaryDisplay() {
        let secondaryDisplay = DisplayGeometry(
            frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        )
        let safariOnSecond = CGRect(x: 1440, y: 0, width: 2560, height: 1415)
        let plan = DockingGeometry.computeLayout(
            safariFrame: safariOnSecond,
            isFullScreen: false,
            displays: [primaryDisplay, secondaryDisplay],
            config: DockingConfig(preferredPanelWidth: 420, autoShrinkSafari: true)
        )

        #expect(plan.mode == .shrunkSafariSideBySide)
        #expect(plan.adjustedSafariFrame == CGRect(x: 1440, y: 0, width: 2140, height: 1415))
        #expect(plan.panelFrame == CGRect(x: 3580, y: 0, width: 420, height: 1415))
    }

    @Test func movementToleranceAvoidsFeedbackJitter() {
        let a = CGRect(x: 1050, y: 70, width: 390, height: 805)
        let b = CGRect(x: 1050.5, y: 70.4, width: 390, height: 805)
        let c = CGRect(x: 1053, y: 70, width: 390, height: 805)

        #expect(DockingGeometry.shouldApplyFrame(current: a, target: b, tolerance: 1.0) == false)
        #expect(DockingGeometry.shouldApplyFrame(current: a, target: c, tolerance: 1.0) == true)
    }
}
