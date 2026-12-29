import Carbon.HIToolbox
import ProoflyCore

/// Global shortcuts, registered only while a suggestion or a notice is on screen.
final class HotKeys {
    var handler: (Shortcut) -> Void = { _ in }
    private var keys: [Shortcut: EventHotKeyRef] = [:]

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let context, let action = Shortcut(rawValue: id.id) {
                Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().handler(action)
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Registers these shortcuts and gives all others back to other apps.
    func enable(_ wanted: Set<Shortcut>) {
        for (action, key) in keys where !wanted.contains(action) {
            UnregisterEventHotKey(key)
            keys[action] = nil
        }
        for action in wanted where keys[action] == nil {
            // No Return here: pressed just after the popup closed, it would reach a messenger and might send the text.
            // Key codes are physical, so the shortcuts work in any keyboard layout.
            let key: Int
            switch action {
            case .fix: key = kVK_ANSI_F
            case .improve: key = kVK_ANSI_G
            case .dismiss: key = kVK_Delete
            }
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x50524F46, id: action.rawValue),
                                GetApplicationEventTarget(), 0, &ref)
            keys[action] = ref
        }
    }
}
