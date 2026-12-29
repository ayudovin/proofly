import AppKit
import ProoflyCore

/// A text view that ignores direct replacement and pastes late or never, like some apps do.
private final class StubbornTextView: NSTextView {
    var board = NSPasteboard.general
    var pasteDelay: Double?
    /// Typed one character at a time once the paste, if any, has landed.
    var typing = ""

    override func setAccessibilitySelectedText(_ text: String?) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.keyCode == 9 else { return super.performKeyEquivalent(with: event) }
        guard let pasteDelay else { type(); return true }
        DispatchQueue.main.asyncAfter(deadline: .now() + pasteDelay) { [self] in
            insertText(board.string(forType: .string) ?? "", replacementRange: selectedRange())
            type()
        }
        return true
    }

    private func type() {
        guard let next = typing.first else { return }
        typing.removeFirst()
        insertText(String(next), replacementRange: selectedRange())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.type() }
    }
}

/// `Proofly --paste-check [notice.png]`: replaces text in the app's own stubborn window, using a private pasteboard.
/// Needs no model and no permission. Do not type while it runs, because the window must stay in front.
@MainActor
enum PasteCheck {
    nonisolated(unsafe) static let board = NSPasteboard(name: .init("local.proofly.paste-check.\(getpid())"))

    static func run(_ controller: AppController, screenshot: String?) {
        Task {
            // Watch only this window, even if the app may read others.
            controller.monitor.shouldWatch = { $0.processIdentifier == getpid() }
            controller.monitor.onPause = nil
            var failures = 0
            let original = "I has a apple.", fixed = "I have an apple.", more = " It is red."
            let text = StubbornTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
            text.board = board
            let window = NSWindow(contentRect: text.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Proofly paste check"
            window.contentView = text
            window.center()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(text)
            await sleep(0.7)
            controller.monitor.start()
            print("Accessibility permission: \(AXIsProcessTrusted())")

            @MainActor func scenario(_ name: String, delay: Double?, typing: String = "", wait: Double, field: String, clipboard: String, notice: Bool,
                          then next: (() -> Void)? = nil) async {
                guard NSApp.isActive else { print("SKIP \(name): the window is not in front"); failures += 1; return }
                board.clearContents()
                board.setString("OLD", forType: .string)
                text.string = "First.\n\(original)\nLast."
                text.setSelectedRange(NSRange(location: 12, length: 0))
                text.pasteDelay = delay
                text.typing = typing
                await sleep(0.1)
                guard let focused = FocusedField.current(pid: getpid()), let target = TextTarget.around(caret: 12, in: focused.text) else {
                    print("FAIL \(name): cannot read the window"); failures += 1; return
                }
                controller.replace(target, in: focused, with: fixed)
                var shown = false
                let end = Date().addingTimeInterval(wait)
                while Date() < end {
                    shown = shown || controller.popup.suggestion?.notice != nil
                    await sleep(0.02)
                }
                let paragraph = text.string.dropFirst("First.\n".count).dropLast("\nLast.".count)
                let now = board.string(forType: .string) ?? "nothing"
                let ok = paragraph == field && now == clipboard && shown == notice
                print("\(ok ? "ok  " : "FAIL") \(name)\n       field: \(paragraph) | clipboard: \(now) | notice: \(shown)")
                if !ok { failures += 1 }
                next?()
            }

            await scenario("pastes at once", delay: 0, wait: 1.2, field: fixed, clipboard: "OLD", notice: false)
            await scenario("pastes at once, user keeps typing", delay: 0, typing: more, wait: 1.5, field: fixed + more, clipboard: "OLD", notice: false)
            await scenario("pastes after 1.5 s", delay: 1.5, wait: 2.8, field: fixed, clipboard: "OLD", notice: false)
            await scenario("pastes after 1.5 s, user keeps typing", delay: 1.5, typing: more, wait: 3.2, field: fixed + more, clipboard: "OLD", notice: false)
            await scenario("pastes after 4 s, before that", delay: 4, wait: 3.2, field: original, clipboard: fixed, notice: true)
            await sleep(2.5)
            let late = text.string.contains(fixed) && board.string(forType: .string) == "OLD" && controller.popup.suggestion == nil
            print("\(late ? "ok  " : "FAIL") pastes after 4 s, after that"); if !late { failures += 1 }
            await scenario("never pastes", delay: nil, wait: 3.2, field: original, clipboard: fixed, notice: true) {
                if let screenshot { try? controller.popup.snapshot()?.write(to: URL(fileURLWithPath: screenshot)) }
                controller.popup.suggestion?.notice?.action()
            }
            let restored = board.string(forType: .string) == "OLD" && controller.popup.suggestion == nil
            print("\(restored ? "ok  " : "FAIL") Restore Clipboard brings the old contents back"); if !restored { failures += 1 }
            await scenario("never pastes, user keeps typing", delay: nil, typing: "Oh", wait: 3.2, field: "Oh", clipboard: fixed, notice: true) {
                controller.restoreClipboard()
            }
            board.releaseGlobally()
            print(failures == 0 ? "PASS" : "\(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}
