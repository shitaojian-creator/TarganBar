//
//  GlobalHotKeyCenter.swift
//  TarganBar
//
//  Zero-polling native Carbon global hotkey registration (no Accessibility permission required).
//

import Carbon
import Foundation

final class GlobalHotKeyCenter {
    static let shared = GlobalHotKeyCenter()

    enum ActionID: UInt32 {
        case toggleNotch = 1
        case openClipboard = 2
        case openTerminal = 3
    }

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [ActionID: EventHotKeyRef] = [:]
    private var callbacks: [ActionID: () -> Void] = [:]
    private let signature: OSType = 0x5452474E // 'TRGN'

    private init() {}

    func install(
        onToggleNotch: @escaping () -> Void,
        onOpenClipboard: @escaping () -> Void,
        onOpenTerminal: @escaping () -> Void
    ) {
        callbacks[.toggleNotch] = onToggleNotch
        callbacks[.openClipboard] = onOpenClipboard
        callbacks[.openTerminal] = onOpenTerminal

        installHandlerIfNeeded()
        registerAll()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            installHandlerIfNeeded()
            registerAll()
        } else {
            unregisterAll()
        }
    }

    func teardown() {
        unregisterAll()
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
            eventHandlerRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let center = Unmanaged<GlobalHotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
                if let action = ActionID(rawValue: hotKeyID.id) {
                    DispatchQueue.main.async {
                        center.callbacks[action]?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &eventHandlerRef
        )
    }

    private func registerAll() {
        unregisterAll()
        // Option + Space -> Toggle Notch
        register(action: .toggleNotch, keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))
        // Shift + Command + V -> Clipboard Tab
        register(action: .openClipboard, keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(cmdKey | shiftKey))
        // Control + ` -> Terminal Tab
        register(action: .openTerminal, keyCode: UInt32(kVK_ANSI_Grave), modifiers: UInt32(controlKey))
    }

    private func register(action: ActionID, keyCode: UInt32, modifiers: UInt32) {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: action.rawValue)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            hotKeyRefs[action] = ref
        }
    }

    private func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
    }
}
