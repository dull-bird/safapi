import CoreGraphics
import Foundation

public enum DockEdge: String, CaseIterable, Codable, Sendable {
    case right
    case left
}

public enum DockPlacementMode: String, Codable, Equatable, Sendable {
    case sideBySide
    case shrunkSafariSideBySide
    case fullScreenOverlay
    case narrowOverlay
}

public struct DisplayGeometry: Equatable, Sendable {
    /// Full display bounds in AppKit screen coordinates (origin bottom-left of primary screen).
    public let frame: CGRect
    /// Usable display bounds excluding menu bar and Dock, in AppKit screen coordinates.
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public struct DockingConfig: Equatable, Sendable {
    public var edge: DockEdge
    public var preferredPanelWidth: CGFloat
    public var minPanelWidth: CGFloat
    public var maxPanelWidth: CGFloat
    public var minSafariWidth: CGFloat
    public var gap: CGFloat
    public var autoShrinkSafari: Bool
    public var autoSplitMaximize: Bool
    public var movementTolerance: CGFloat

    public init(
        edge: DockEdge = .right,
        preferredPanelWidth: CGFloat = 390,
        minPanelWidth: CGFloat = 300,
        maxPanelWidth: CGFloat = 620,
        minSafariWidth: CGFloat = 540,
        gap: CGFloat = 0,
        autoShrinkSafari: Bool = true,
        autoSplitMaximize: Bool = true,
        movementTolerance: CGFloat = 1.0
    ) {
        self.edge = edge
        self.preferredPanelWidth = preferredPanelWidth
        self.minPanelWidth = minPanelWidth
        self.maxPanelWidth = maxPanelWidth
        self.minSafariWidth = minSafariWidth
        self.gap = gap
        self.autoShrinkSafari = autoShrinkSafari
        self.autoSplitMaximize = autoSplitMaximize
        self.movementTolerance = movementTolerance
    }
}

public struct DockLayoutPlan: Equatable, Sendable {
    /// Target companion panel frame in AppKit screen coordinates.
    public let panelFrame: CGRect
    /// Non-nil when Safari should be resized/moved to make room, in AppKit screen coordinates.
    public let adjustedSafariFrame: CGRect?
    public let mode: DockPlacementMode

    public init(panelFrame: CGRect, adjustedSafariFrame: CGRect?, mode: DockPlacementMode) {
        self.panelFrame = panelFrame
        self.adjustedSafariFrame = adjustedSafariFrame
        self.mode = mode
    }
}

public enum DockingGeometry {
    /// Converts a top-left-origin Accessibility/CGWindow rect into AppKit bottom-left-origin screen coordinates.
    /// `primaryScreenHeight` is the height of the primary display (the screen whose AppKit frame starts at (0, 0)).
    public static func axToAppKit(_ axRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: axRect.origin.x,
            y: primaryScreenHeight - (axRect.origin.y + axRect.size.height),
            width: axRect.size.width,
            height: axRect.size.height
        )
    }

    /// Converts an AppKit bottom-left-origin screen rect into top-left-origin Accessibility/CGWindow coordinates.
    public static func appKitToAX(_ appKitRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: appKitRect.origin.x,
            y: primaryScreenHeight - (appKitRect.origin.y + appKitRect.size.height),
            width: appKitRect.size.width,
            height: appKitRect.size.height
        )
    }

    /// Returns true if `current` and `target` differ enough to warrant applying a window frame update.
    public static func shouldApplyFrame(
        current: CGRect,
        target: CGRect,
        tolerance: CGFloat = 1.0
    ) -> Bool {
        abs(current.origin.x - target.origin.x) > tolerance
            || abs(current.origin.y - target.origin.y) > tolerance
            || abs(current.size.width - target.size.width) > tolerance
            || abs(current.size.height - target.size.height) > tolerance
    }

    /// Returns true if two rectangles overlap by more than `tolerance` points on both axes.
    public static func framesOverlap(
        _ a: CGRect,
        _ b: CGRect,
        tolerance: CGFloat = 2.0
    ) -> Bool {
        let intersection = a.intersection(b)
        guard !intersection.isNull, !intersection.isEmpty else { return false }
        return intersection.width > tolerance && intersection.height > tolerance
    }

    /// Picks the display that best contains `windowFrame` (largest intersection area, fallback nearest center).
    public static func targetDisplay(
        for windowFrame: CGRect,
        displays: [DisplayGeometry]
    ) -> DisplayGeometry? {
        guard !displays.isEmpty else { return nil }

        var bestDisplay = displays[0]
        var bestArea: CGFloat = -1
        for display in displays {
            let intersection = display.frame.intersection(windowFrame)
            let area = intersection.isNull ? 0 : intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestDisplay = display
            }
        }
        if bestArea > 0 {
            return bestDisplay
        }

        let center = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        return displays.min { lhs, rhs in
            let lDist = hypot(lhs.frame.midX - center.x, lhs.frame.midY - center.y)
            let rDist = hypot(rhs.frame.midX - center.x, rhs.frame.midY - center.y)
            return lDist < rDist
        }
    }

    /// Computes where the companion panel should snap and whether Safari should be auto-adjusted to make space.
    public static func computeLayout(
        safariFrame: CGRect,
        isFullScreen: Bool,
        displays: [DisplayGeometry],
        config: DockingConfig
    ) -> DockLayoutPlan {
        let fallbackDisplay = DisplayGeometry(frame: safariFrame, visibleFrame: safariFrame)
        let display = targetDisplay(for: safariFrame, displays: displays) ?? fallbackDisplay
        let visible = display.visibleFrame

        let effectiveMaxPanelWidth = max(
            config.minPanelWidth,
            min(config.maxPanelWidth, floor(visible.width * 0.45))
        )
        let desiredPanelWidth = clamp(
            config.preferredPanelWidth,
            min: config.minPanelWidth,
            max: effectiveMaxPanelWidth
        )

        // Detect native macOS full-screen space (cannot shrink Safari; gracefully float along edge).
        let looksFullScreen = isFullScreen || (
            abs(safariFrame.width - display.frame.width) <= 2
                && abs(safariFrame.height - display.frame.height) <= 2
                && display.frame.height > display.visibleFrame.height + 10
        )

        if looksFullScreen {
            let insetRight: CGFloat = 12
            let insetTop: CGFloat = 46
            let insetBottom: CGFloat = 12
            let panelHeight = max(320, display.frame.height - insetTop - insetBottom)
            let panelWidth = min(desiredPanelWidth, max(config.minPanelWidth, display.frame.width - 24))
            let panelX: CGFloat = config.edge == .right
                ? (display.frame.maxX - panelWidth - insetRight)
                : (display.frame.minX + insetRight)
            let panelY = display.frame.minY + insetBottom
            return DockLayoutPlan(
                panelFrame: CGRect(x: panelX, y: panelY, width: panelWidth, height: panelHeight).integral,
                adjustedSafariFrame: nil,
                mode: .fullScreenOverlay
            )
        }

        // Match Safari's vertical span while clamping inside visible display bounds.
        let panelY = clamp(safariFrame.minY, min: visible.minY, max: max(visible.minY, visible.maxY - 240))
        let maxAvailHeight = max(240, visible.maxY - panelY)
        let panelHeight = clamp(safariFrame.height, min: min(240, maxAvailHeight), max: maxAvailHeight)

        switch config.edge {
        case .right:
            return computeRightEdgeLayout(
                safariFrame: safariFrame,
                visible: visible,
                panelY: panelY,
                panelHeight: panelHeight,
                desiredPanelWidth: desiredPanelWidth,
                config: config
            )
        case .left:
            return computeLeftEdgeLayout(
                safariFrame: safariFrame,
                visible: visible,
                panelY: panelY,
                panelHeight: panelHeight,
                desiredPanelWidth: desiredPanelWidth,
                config: config
            )
        }
    }

    private static func computeRightEdgeLayout(
        safariFrame: CGRect,
        visible: CGRect,
        panelY: CGFloat,
        panelHeight: CGFloat,
        desiredPanelWidth: CGFloat,
        config: DockingConfig
    ) -> DockLayoutPlan {
        let gap = max(0, config.gap)
        let canFitSideBySide = (config.minSafariWidth + gap + config.minPanelWidth) <= visible.width

        // True split-screen mode: Safari automatically fills the entire usable left area and SafariPi takes the right edge.
        if config.autoShrinkSafari && config.autoSplitMaximize && canFitSideBySide {
            let panelWidth = min(
                desiredPanelWidth,
                max(config.minPanelWidth, visible.width - config.minSafariWidth - gap)
            )
            let safariWidth = visible.width - panelWidth - gap
            let adjustedSafari = CGRect(
                x: visible.minX,
                y: visible.minY,
                width: safariWidth,
                height: visible.height
            ).integral
            let panelFrame = CGRect(
                x: visible.maxX - panelWidth,
                y: visible.minY,
                width: panelWidth,
                height: visible.height
            ).integral
            let safariChanged = shouldApplyFrame(
                current: safariFrame,
                target: adjustedSafari,
                tolerance: config.movementTolerance
            )
            return DockLayoutPlan(
                panelFrame: panelFrame,
                adjustedSafariFrame: safariChanged ? adjustedSafari : nil,
                mode: safariChanged ? .shrunkSafariSideBySide : .sideBySide
            )
        }

        let availableRight = visible.maxX - safariFrame.maxX

        // Enough room on the right already: snap cleanly without touching Safari.
        if availableRight >= desiredPanelWidth + gap {
            let panelFrame = CGRect(
                x: safariFrame.maxX + gap,
                y: panelY,
                width: desiredPanelWidth,
                height: panelHeight
            ).integral
            return DockLayoutPlan(panelFrame: panelFrame, adjustedSafariFrame: nil, mode: .sideBySide)
        }

        // Auto-adjust Safari (shift left first if possible, then shrink width) while respecting minSafariWidth.
        if config.autoShrinkSafari && canFitSideBySide {
            let panelWidth = min(
                desiredPanelWidth,
                max(config.minPanelWidth, visible.width - config.minSafariWidth - gap)
            )
            let overflow = (safariFrame.maxX + gap + panelWidth) - visible.maxX
            let freeOnLeft = max(0, safariFrame.minX - visible.minX)
            let shiftLeft = min(overflow, freeOnLeft)
            let remainingShrink = max(0, overflow - shiftLeft)

            let newSafariX = safariFrame.minX - shiftLeft
            let newSafariWidth = max(config.minSafariWidth, safariFrame.width - remainingShrink)
            let adjustedSafari = CGRect(
                x: newSafariX,
                y: safariFrame.minY,
                width: newSafariWidth,
                height: safariFrame.height
            ).integral

            let panelX = min(adjustedSafari.maxX + gap, visible.maxX - panelWidth)
            let panelFrame = CGRect(
                x: panelX,
                y: panelY,
                width: panelWidth,
                height: panelHeight
            ).integral

            let safariChanged = shouldApplyFrame(
                current: safariFrame,
                target: adjustedSafari,
                tolerance: config.movementTolerance
            )
            return DockLayoutPlan(
                panelFrame: panelFrame,
                adjustedSafariFrame: safariChanged ? adjustedSafari : nil,
                mode: safariChanged ? .shrunkSafariSideBySide : .sideBySide
            )
        }

        // Not auto-shrinking, or display too narrow to fit side-by-side:
        if availableRight >= config.minPanelWidth + gap {
            let fitWidth = floor(availableRight - gap)
            let panelFrame = CGRect(
                x: safariFrame.maxX + gap,
                y: panelY,
                width: fitWidth,
                height: panelHeight
            ).integral
            return DockLayoutPlan(panelFrame: panelFrame, adjustedSafariFrame: nil, mode: .sideBySide)
        }

        // Graceful overlay at right edge of visible display so panel never goes off-screen.
        let overlayWidth = min(desiredPanelWidth, max(config.minPanelWidth, visible.width - 24))
        let panelFrame = CGRect(
            x: visible.maxX - overlayWidth,
            y: panelY,
            width: overlayWidth,
            height: panelHeight
        ).integral
        return DockLayoutPlan(panelFrame: panelFrame, adjustedSafariFrame: nil, mode: .narrowOverlay)
    }

    private static func computeLeftEdgeLayout(
        safariFrame: CGRect,
        visible: CGRect,
        panelY: CGFloat,
        panelHeight: CGFloat,
        desiredPanelWidth: CGFloat,
        config: DockingConfig
    ) -> DockLayoutPlan {
        let gap = max(0, config.gap)
        let canFitSideBySide = (config.minSafariWidth + gap + config.minPanelWidth) <= visible.width

        if config.autoShrinkSafari && config.autoSplitMaximize && canFitSideBySide {
            let panelWidth = min(
                desiredPanelWidth,
                max(config.minPanelWidth, visible.width - config.minSafariWidth - gap)
            )
            let safariWidth = visible.width - panelWidth - gap
            let panelFrame = CGRect(
                x: visible.minX,
                y: visible.minY,
                width: panelWidth,
                height: visible.height
            ).integral
            let adjustedSafari = CGRect(
                x: visible.minX + panelWidth + gap,
                y: visible.minY,
                width: safariWidth,
                height: visible.height
            ).integral
            let safariChanged = shouldApplyFrame(
                current: safariFrame,
                target: adjustedSafari,
                tolerance: config.movementTolerance
            )
            return DockLayoutPlan(
                panelFrame: panelFrame,
                adjustedSafariFrame: safariChanged ? adjustedSafari : nil,
                mode: safariChanged ? .shrunkSafariSideBySide : .sideBySide
            )
        }

        let availableLeft = safariFrame.minX - visible.minX

        if availableLeft >= desiredPanelWidth + gap {
            let panelFrame = CGRect(
                x: safariFrame.minX - gap - desiredPanelWidth,
                y: panelY,
                width: desiredPanelWidth,
                height: panelHeight
            ).integral
            return DockLayoutPlan(panelFrame: panelFrame, adjustedSafariFrame: nil, mode: .sideBySide)
        }

        if config.autoShrinkSafari && canFitSideBySide {
            let panelWidth = min(
                desiredPanelWidth,
                max(config.minPanelWidth, visible.width - config.minSafariWidth - gap)
            )
            let overflow = (visible.minX + panelWidth + gap) - safariFrame.minX
            let freeOnRight = max(0, visible.maxX - safariFrame.maxX)
            let shiftRight = min(overflow, freeOnRight)
            let remainingShrink = max(0, overflow - shiftRight)

            let newSafariX = safariFrame.minX + shiftRight + remainingShrink
            let newSafariWidth = max(config.minSafariWidth, safariFrame.width - remainingShrink)
            let adjustedSafari = CGRect(
                x: min(newSafariX, visible.maxX - newSafariWidth),
                y: safariFrame.minY,
                width: newSafariWidth,
                height: safariFrame.height
            ).integral

            let panelX = max(visible.minX, adjustedSafari.minX - gap - panelWidth)
            let panelFrame = CGRect(
                x: panelX,
                y: panelY,
                width: panelWidth,
                height: panelHeight
            ).integral

            let safariChanged = shouldApplyFrame(
                current: safariFrame,
                target: adjustedSafari,
                tolerance: config.movementTolerance
            )
            return DockLayoutPlan(
                panelFrame: panelFrame,
                adjustedSafariFrame: safariChanged ? adjustedSafari : nil,
                mode: safariChanged ? .shrunkSafariSideBySide : .sideBySide
            )
        }

        if availableLeft >= config.minPanelWidth + gap {
            let fitWidth = floor(availableLeft - gap)
            let panelFrame = CGRect(
                x: safariFrame.minX - gap - fitWidth,
                y: panelY,
                width: fitWidth,
                height: panelHeight
            ).integral
            return DockLayoutPlan(panelFrame: panelFrame, adjustedSafariFrame: nil, mode: .sideBySide)
        }

        let overlayWidth = min(desiredPanelWidth, max(config.minPanelWidth, visible.width - 24))
        let panelFrame = CGRect(
            x: visible.minX,
            y: panelY,
            width: overlayWidth,
            height: panelHeight
        ).integral
        return DockLayoutPlan(panelFrame: panelFrame, adjustedSafariFrame: nil, mode: .narrowOverlay)
    }

    private static func clamp(_ value: CGFloat, min minValue: CGFloat, max maxValue: CGFloat) -> CGFloat {
        if maxValue < minValue { return minValue }
        return Swift.min(Swift.max(value, minValue), maxValue)
    }
}
