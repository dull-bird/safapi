import Carbon
import Foundation

@MainActor
final class GlobalHotkeyManager {
    private nonisolated(unsafe) var toggleHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var selectionHotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void
    private let onCaptureSelection: (@MainActor () -> Void)?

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

    /// Registers Option + Shift + P (toggle panel) and Option + Shift + A (add Safari selection to chat)
    /// using Carbon RegisterEventHotKey (no Input Monitoring TCC required).
    @discardableResult
    func registerDefaultHotkey() -> Bool {
        unregister()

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

        guard installStatus == noErr else {
            return false
        }

        let modifiers = UInt32(optionKey | shiftKey)
        let toggleID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.toggleHotKeyID)
        let regStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_P),
            modifiers,
            toggleID,
            GetApplicationEventTarget(),
            0,
            &toggleHotKeyRef
        )

        if regStatus != noErr {
            unregister()
            return false
        }

        if onCaptureSelection != nil {
            let selectionID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.selectionHotKeyID)
            _ = RegisterEventHotKey(
                UInt32(kVK_ANSI_A),
                modifiers,
                selectionID,
                GetApplicationEventTarget(),
                0,
                &selectionHotKeyRef
            )
        }
        return true
    }

    func unregister() {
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
