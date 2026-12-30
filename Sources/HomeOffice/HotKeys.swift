import Carbon.HIToolbox

/// Shortcuts that work from any app, all with ⌃⌥⌘. Carbon hot keys need no permission.
@MainActor
final class HotKeys {
    static let modifiers = "⌃⌥⌘"
    /// The keys 1 to 9 of the main keyboard.
    static let digits = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]

    private var keys: [Int: (reference: EventHotKeyRef, action: () -> Void)] = [:]
    private var handler: EventHandlerRef?

    /// Replaces the action of a key. Returns false if another app already uses the shortcut.
    func set(_ keyCode: Int, action: @escaping () -> Void) -> Bool {
        remove(keyCode)
        if handler == nil { installHandler() }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(controlKey | optionKey | cmdKey),
            EventHotKeyID(signature: 0x484F_4D4D, id: UInt32(keyCode)), GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        keys[keyCode] = (reference, action)
        return true
    }

    func remove(_ keyCode: Int) {
        if let key = keys.removeValue(forKey: keyCode) { UnregisterEventHotKey(key.reference) }
    }

    private func installHandler() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id)
            let hotKeys = Unmanaged<HotKeys>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { hotKeys.keys[Int(id.id)]?.action() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
