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

extension FocusedField: ReplaceableField {
    func currentText() -> String? { Self.onSafeThread(pid) { Self.copy(element, kAXValueAttribute) as? String } }
    func selectedText() -> String? { Self.onSafeThread(pid) { Self.copy(element, kAXSelectedTextAttribute) as? String } }

    func select(_ range: NSRange) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return Self.onSafeThread(pid) { AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success }
    }

    func replaceSelection(with text: String) -> DirectResult {
        switch Self.onSafeThread(pid, { AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) }) {
        case .success: return .accepted
        case .cannotComplete: return .noAnswer
        default: return .refused
        }
    }

    func pressPaste() -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = PasteKey.current()
        let events = [true, false].compactMap { CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: $0) }
        guard events.count == 2 else { return false }
        for event in events {
            event.flags = .maskCommand
            // Our own window works without the permission that sending keys to other apps needs.
            if pid == getpid(), let own = NSEvent(cgEvent: event) { NSApp.postEvent(own, atStart: false) } else { event.postToPid(pid) }
        }
        return true
    }

    var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    var isGone: Bool { kill(pid, 0) == -1 && errno == ESRCH }
}
