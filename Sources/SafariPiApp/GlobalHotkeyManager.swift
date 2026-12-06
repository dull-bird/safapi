import Carbon
import Foundation
import SafariPiCore

@MainActor
final class GlobalHotkeyManager {
    private nonisolated(unsafe) var toggleHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var selectionHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void
    private let onCaptureSelection: (@MainActor () -> Void)?
    private var currentToggleShortcut: GlobalShortcut = .defaultToggle
    private var isTogglePausedForRecording = false

    // Signature 'SPi1'
    private static let hotKeySignature: OSType = 0x5350_6931
    private static let toggleHotKeyID: UInt32 = 1
    private static let selectionHotKeyID: UInt32 = 2

    init(
        onTrigger: @escaping @MainActor () -> Void,
        onCaptureSelection: (@MainActor () -> Void)? = nil
    ) {
        self.onTrigger = onTrigger
        self.onCaptureSelection = onCaptureSelection
    }

    /// Registers the toggle panel shortcut (default Option + Shift + P) and Option + Shift + A (add Safari selection to chat)
    /// using Carbon RegisterEventHotKey (no Input Monitoring TCC required).
    @discardableResult
    func registerDefaultHotkey() -> Bool {
        register(toggleShortcut: .defaultToggle)
    }

    @discardableResult
    func register(toggleShortcut: GlobalShortcut) -> Bool {
        guard toggleShortcut.isValid else { return false }
        guard ensureEventHandlerInstalled() else { return false }
        registerSelectionHotkeyIfNeeded()

        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
            self.toggleHotKeyRef = nil
        }

        var newRef: EventHotKeyRef?
        let toggleID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.toggleHotKeyID)
        let status = RegisterEventHotKey(
            toggleShortcut.keyCode,
            toggleShortcut.carbonModifiers,
            toggleID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        if status == noErr, let newRef {
            toggleHotKeyRef = newRef
            currentToggleShortcut = toggleShortcut
            isTogglePausedForRecording = false
            return true
        }

        // Roll back to previous working toggle shortcut if registration failed.
        if currentToggleShortcut.isValid {
            var rollbackRef: EventHotKeyRef?
            let rollbackStatus = RegisterEventHotKey(
                currentToggleShortcut.keyCode,
                currentToggleShortcut.carbonModifiers,
                toggleID,
                GetApplicationEventTarget(),
                0,
                &rollbackRef
            )
            if rollbackStatus == noErr {
                toggleHotKeyRef = rollbackRef
            }
        }
        return false
    }

    func pauseToggleForRecording() {
        isTogglePausedForRecording = true
        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
            self.toggleHotKeyRef = nil
        }
    }

    func resumeToggleAfterRecording() {
        guard isTogglePausedForRecording else { return }
        isTogglePausedForRecording = false
        _ = register(toggleShortcut: currentToggleShortcut)
    }

    private func ensureEventHandlerInstalled() -> Bool {
        if eventHandlerRef != nil { return true }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var incomingID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &incomingID
                )
                guard status == noErr,
                      incomingID.signature == GlobalHotkeyManager.hotKeySignature else {
                    return OSStatus(eventNotHandledErr)
                }

                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                if incomingID.id == GlobalHotkeyManager.toggleHotKeyID {
                    Task { @MainActor in manager.onTrigger() }
                    return noErr
                }
                if incomingID.id == GlobalHotkeyManager.selectionHotKeyID {
                    Task { @MainActor in manager.onCaptureSelection?() }
                    return noErr
                }
                return OSStatus(eventNotHandledErr)
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
        return installStatus == noErr
    }

    private func registerSelectionHotkeyIfNeeded() {
        guard onCaptureSelection != nil, selectionHotKeyRef == nil else { return }
        let selectionID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.selectionHotKeyID)
        _ = RegisterEventHotKey(
            UInt32(kVK_ANSI_A),
            UInt32(optionKey | shiftKey),
            selectionID,
            GetApplicationEventTarget(),
            0,
            &selectionHotKeyRef
        )
    }

    func unregister() {
        isTogglePausedForRecording = false
        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
            self.toggleHotKeyRef = nil
        }
        if let selectionHotKeyRef {
            UnregisterEventHotKey(selectionHotKeyRef)
            self.selectionHotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    deinit {
        if let toggleHotKeyRef {
            UnregisterEventHotKey(toggleHotKeyRef)
        }
        if let selectionHotKeyRef {
            UnregisterEventHotKey(selectionHotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}
