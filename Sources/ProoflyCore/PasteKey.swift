import Carbon.HIToolbox
import Foundation

/// Finds the key for ⌘V. A key event carries a key position, and on layouts such as Dvorak or Turkish F the letter V is elsewhere.
public enum PasteKey {
    /// Where V is on most layouts.
    static let usual = UInt16(kVK_ANSI_V)

    /// The key for the layout in use now. Call it from any thread, right before pasting, because the user can switch layouts at any time.
    public static func current(layout: () -> Data? = layoutInUse) -> UInt16 {
        // Apple requires apps to read input sources on the main thread.
        func find() -> UInt16 { layout().flatMap { key(in: $0) } ?? usual }
        return Thread.isMainThread ? find() : DispatchQueue.main.sync(execute: find)
    }

    /// The key that types V while Command is held, or nil if there is none. Some layouts change with Command: Russian ones switch to
    /// Latin letters, and "Dvorak - QWERTY ⌘" to QWERTY.
    public static func key(in layout: Data) -> UInt16? {
        ([usual] + (0..<128)).first { letter($0, in: layout)?.lowercased() == "v" }
    }

    /// Input methods such as Japanese have no layout of their own. For them, this is the layout they use.
    public static func layoutInUse() -> Data? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        return data(of: source)
    }

    public static func data(of source: TISInputSource) -> Data? {
        guard let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
    }

    /// What the key types while Command is held.
    static func letter(_ key: UInt16, in layout: Data) -> String? {
        layout.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeys: UInt32 = 0, length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
            return status == noErr ? String(utf16CodeUnits: characters, count: length) : nil
        }
    }
}
