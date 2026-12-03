import AppKit
import ApplicationServices
import Combine
import Foundation

@MainActor
final class PermissionsManager: ObservableObject {
    @Published private(set) var isAccessibilityTrusted: Bool = false

    private var pollTask: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private var hasRequestedThisLaunch = false
    private let checkTrust: () -> Bool
    private let prompt: () -> Void
    private let openSettings: (() -> Void)?

    init(checkTrust: @escaping () -> Bool = { AXIsProcessTrusted() }, prompt: @escaping () -> Void = {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }, openSettings: (() -> Void)? = nil) {
        self.checkTrust = checkTrust; self.prompt = prompt; self.openSettings = openSettings
        refresh()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }

    func refresh() {
        // Read-only check; never triggers a macOS permission dialog.
        let trusted = checkTrust()
        if trusted != isAccessibilityTrusted {
            isAccessibilityTrusted = trusted
        }
    }

    /// Explicit clicks only. Never reprompt this launch or prompt an already trusted process.
    func requestAccessibilityPermission() {
        refresh()
        guard !isAccessibilityTrusted else { return }
        if !hasRequestedThisLaunch { hasRequestedThisLaunch = true; prompt() }
        if let openSettings { openSettings() } else { openAccessibilitySettings() }
        startTransientTrustPolling()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Briefly checks for grant completion after user opens System Settings, then stops automatically.
    private func startTransientTrustPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                self.refresh()
                if self.isAccessibilityTrusted {
                    return
                }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver); self.activationObserver = nil }
    }
}
