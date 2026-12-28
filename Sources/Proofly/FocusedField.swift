import AppKit
import ApplicationServices
import ProoflyCore

/// The text field the user is typing in, read through the Accessibility API.
/// Calls can block on a slow app, so use it from `FieldMonitor.queue` only.
struct FocusedField {
    let element: AXUIElement
    let pid: pid_t
    let text: String
    let caret: Int

    /// Calls into our own window run AppKit code directly, so they must happen on the main thread.
    private static func onSafeThread<T>(_ pid: pid_t, _ body: () -> T) -> T {
        pid == getpid() && !Thread.isMainThread ? DispatchQueue.main.sync(execute: body) : body()
    }

    static func current(pid: pid_t) -> FocusedField? { onSafeThread(pid) { read(pid: pid) } }

    func bounds(of range: NSRange) -> NSRect? { Self.onSafeThread(pid) { readBounds(of: range) } }

    /// Replaces the target if it is still in the field unchanged. Returns true once the field shows the new text.
    func replace(_ target: TextTarget, with replacement: String) -> Bool {
        Self.onSafeThread(pid) { write(target, replacement) }
    }

    private static func read(pid: pid_t) -> FocusedField? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        guard let focused = copy(app, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.4)

        // Never read password fields.
        if copy(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return nil }
        let role = copy(element, kAXRoleAttribute) as? String ?? ""
        guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role) || isEditable(element) else { return nil }

        if let count = copy(element, kAXNumberOfCharactersAttribute) as? Int, count > 200_000 { return nil }
        guard let text = copy(element, kAXValueAttribute) as? String, let selection = selectedRange(element) else { return nil }
        guard selection.length == 0 else { return nil }  // do not interfere with a selection
        return FocusedField(element: element, pid: pid, text: text, caret: selection.location)
    }

    /// Chromium and Electron apps expose their text only after this request.
    static func requestAccess(pid: pid_t, bundleID: String?) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let chromium = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi"]
        if let bundleID, chromium.contains(bundleID) {
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    /// Screen rectangle of a text range in AppKit coordinates.
    private func readBounds(of range: NSRange) -> NSRect? {
        var cfRange = CFRange(location: range.location, length: range.length)
        var result: CFTypeRef?
        if let value = AXValueCreate(.cfRange, &cfRange),
           AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, value, &result) == .success,
           let result, CFGetTypeID(result) == AXValueGetTypeID() {
            var rect = CGRect.zero
            if AXValueGetValue(result as! AXValue, .cgRect, &rect), rect.height > 1, rect.width > 0 { return Self.flip(rect) }
        }
        var origin = CGPoint.zero, size = CGSize.zero
        guard let p = Self.copy(element, kAXPositionAttribute), let s = Self.copy(element, kAXSizeAttribute),
              AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return Self.flip(CGRect(origin: origin, size: size))
    }

    private func write(_ target: TextTarget, _ replacement: String) -> Bool {
        guard let now = Self.copy(element, kAXValueAttribute) as? String, let range = target.locate(in: now) else { return false }
        let expected = (now as NSString).replacingCharacters(in: range, with: replacement)

        func succeeded() -> Bool {
            for _ in 0..<10 {
                if Self.copy(element, kAXValueAttribute) as? String == expected { return true }
                usleep(60_000)
            }
            return false
        }

        guard select(range) else { return false }
        if AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFString) == .success, succeeded() { return true }

        // Some apps ignore the call above. Paste instead, but only over exactly the original text.
        guard Self.copy(element, kAXValueAttribute) as? String == now, select(range) else { return false }
        usleep(60_000)
        guard Self.copy(element, kAXSelectedTextAttribute) as? String == target.text,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        return Self.paste(replacement, into: pid, until: succeeded)
    }

    private func select(_ range: NSRange) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    private static func paste(_ text: String, into pid: pid_t, until done: () -> Bool) -> Bool {
        let board = NSPasteboard.general
        let saved: [NSPasteboardItem] = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.writeObjects([item])
        let ours = board.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)  // V
            event?.flags = .maskCommand
            event?.postToPid(pid)
        }
        let result = done()
        if board.changeCount == ours {
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
        return result
    }

    private static func isEditable(_ element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success && settable.boolValue
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        guard let value = copy(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func flip(_ rect: CGRect) -> NSRect {
        let height = CGDisplayBounds(CGMainDisplayID()).height
        return NSRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}
