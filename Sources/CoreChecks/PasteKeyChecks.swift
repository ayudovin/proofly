import Carbon.HIToolbox
import Foundation
import ProoflyCore

/// Reads the layouts that come with macOS. It does not select or enable any, so the user's keyboard stays as it is.
@MainActor
func checkPasteKey() async {
    func layout(_ name: String) -> Data? {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
        let found = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        return found?.first.flatMap(PasteKey.data)
    }
    func key(_ name: String) -> UInt16? { layout(name).flatMap(PasteKey.key) }

    check("⌘V: usual key on US, French and German", ["US", "ABC", "French", "German"].allSatisfy { key($0) == 9 })
    check("⌘V: usual key on layouts without Latin letters", ["Russian", "RussianWin", "Greek", "Hebrew", "Arabic"].allSatisfy { key($0) == 9 })
    check("⌘V: follows V on Dvorak and Turkish F", key("Dvorak") == 47 && key("Dvorak-Right") == 43 && key("Turkish") == 8)
    check("⌘V: uses the letters with Command on Dvorak - QWERTY ⌘", key("DVORAK-QWERTYCMD") == 9)
    check("⌘V: usual key if the layout has no V or cannot be read", layout("Turkmen") != nil && key("Turkmen") == nil
        && PasteKey.current { layout("Turkmen") } == 9 && PasteKey.current { nil } == 9)

    // The app pastes from a background thread, and the user can switch layouts between two pastes.
    let dvorak = layout("Dvorak"), us = layout("US")
    let keys = await Task.detached {
        var inUse = dvorak, onMain = true
        func current() -> UInt16 { PasteKey.current { onMain = onMain && Thread.isMainThread; return inUse } }
        let first = current()
        inUse = us
        return onMain ? [first, current()] : []
    }.value
    check("⌘V: reads the layout for each paste, on the main thread", keys == [47, 9])
    let (real, same) = await Task.detached { (PasteKey.current(), DispatchQueue.main.sync { PasteKey.layoutInUse().flatMap(PasteKey.key) ?? 9 }) }.value
    check("⌘V: reads the layout in use from another thread", real == same)
}
