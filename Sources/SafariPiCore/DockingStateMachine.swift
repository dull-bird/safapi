import Foundation

public enum FrontmostApp: Equatable, Sendable {
    case safari
    case safariPi
    case other
}

public enum PanelWindowLevel: Equatable, Sendable {
    case normal
    case floating
}

public enum PanelOrderAction: Equatable, Sendable {
    case none
    case orderAboveSafari
    case makeKeyAndFront
    case orderOut
}

public struct DockingStateInput: Equatable, Sendable {
    public var isPanelEnabled: Bool
    public var autoAttachWhenSafariActivates: Bool
    public var isPinnedOnTop: Bool
    public var frontmostApp: FrontmostApp
    public var isSafariRunning: Bool
    public var isSafariHidden: Bool
    public var hasTrackedSafariWindow: Bool
    public var isTrackedWindowMinimized: Bool
    public var placementMode: DockPlacementMode
    public var allowStandaloneWithoutSafariWindow: Bool

    public init(
        isPanelEnabled: Bool,
        autoAttachWhenSafariActivates: Bool,
        isPinnedOnTop: Bool,
        frontmostApp: FrontmostApp,
        isSafariRunning: Bool,
        isSafariHidden: Bool,
        hasTrackedSafariWindow: Bool,
        isTrackedWindowMinimized: Bool,
        placementMode: DockPlacementMode,
        allowStandaloneWithoutSafariWindow: Bool = true
    ) {
        self.isPanelEnabled = isPanelEnabled
        self.autoAttachWhenSafariActivates = autoAttachWhenSafariActivates
        self.isPinnedOnTop = isPinnedOnTop
        self.frontmostApp = frontmostApp
        self.isSafariRunning = isSafariRunning
        self.isSafariHidden = isSafariHidden
        self.hasTrackedSafariWindow = hasTrackedSafariWindow
        self.isTrackedWindowMinimized = isTrackedWindowMinimized
        self.placementMode = placementMode
        self.allowStandaloneWithoutSafariWindow = allowStandaloneWithoutSafariWindow
    }
}

public struct PanelPresentation: Equatable, Sendable {
    public let isVisible: Bool
    public let windowLevel: PanelWindowLevel
    public let orderAction: PanelOrderAction

    public init(isVisible: Bool, windowLevel: PanelWindowLevel, orderAction: PanelOrderAction) {
        self.isVisible = isVisible
        self.windowLevel = windowLevel
        self.orderAction = orderAction
    }
}

public enum DockingStateMachine {
    public static func evaluate(_ input: DockingStateInput) -> PanelPresentation {
        let effectivelyEnabled = input.isPanelEnabled
            || (input.autoAttachWhenSafariActivates && input.frontmostApp == .safari && input.hasTrackedSafariWindow)

        guard effectivelyEnabled else {
            return PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut)
        }

        if input.isPinnedOnTop {
            let action: PanelOrderAction = input.frontmostApp == .safariPi ? .makeKeyAndFront : .orderAboveSafari
            return PanelPresentation(isVisible: true, windowLevel: .floating, orderAction: action)
        }

        // Once docked to a real Safari window, closing all Safari windows or quitting Safari
        // automatically hides the sidecar panel (even if macOS activates SafaPi as Safari closes).
        if !input.allowStandaloneWithoutSafariWindow && (!input.isSafariRunning || !input.hasTrackedSafariWindow) {
            return PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut)
        }

        let isOverlay = input.placementMode == .fullScreenOverlay || input.placementMode == .narrowOverlay

        // If user explicitly interacts with SafariPi itself, keep it visible even when Safari has no open window.
        if input.frontmostApp == .safariPi {
            return PanelPresentation(
                isVisible: true,
                windowLevel: isOverlay ? .floating : .normal,
                orderAction: .makeKeyAndFront
            )
        }

        // An explicitly opened standalone panel (including the permissions UI)
        // must survive activation notifications before AX tracking is available.
        if input.isPanelEnabled && !input.hasTrackedSafariWindow {
            return PanelPresentation(isVisible: true, windowLevel: .normal, orderAction: .none)
        }

        // When Safari is hidden or the tracked window is minimized, stay out of the way.
        guard input.isSafariRunning,
              !input.isSafariHidden,
              input.hasTrackedSafariWindow,
              !input.isTrackedWindowMinimized else {
            return PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut)
        }

        switch input.frontmostApp {
        case .safari:
            return PanelPresentation(
                isVisible: true,
                windowLevel: isOverlay ? .floating : .normal,
                orderAction: .orderAboveSafari
            )
        case .other:
            if isOverlay {
                // Never leave a floating overlay hovering over Zotero, Terminal, or other apps.
                return PanelPresentation(isVisible: false, windowLevel: .normal, orderAction: .orderOut)
            }
            // In normal side-by-side mode, keep normal window level so the newly active app naturally layers above.
            return PanelPresentation(isVisible: true, windowLevel: .normal, orderAction: .none)
        case .safariPi:
            return PanelPresentation(
                isVisible: true,
                windowLevel: isOverlay ? .floating : .normal,
                orderAction: .makeKeyAndFront
            )
        }
    }
}
