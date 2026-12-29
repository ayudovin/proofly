import AppKit
import ProoflyCore

/// A text view that ignores direct replacement and pastes late or never, like some apps do.
private final class StubbornTextView: NSTextView {
    var board = NSPasteboard.general
    var pasteDelay: Double?
    var curlyQuotes = false
    /// Typed one character at a time once the paste, if any, has landed.
    var typing = ""

    override func setAccessibilitySelectedText(_ text: String?) {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.keyCode == 9 else { return super.performKeyEquivalent(with: event) }
        guard let pasteDelay else { type(); return true }
        DispatchQueue.main.asyncAfter(deadline: .now() + pasteDelay) { [self] in
            let pasted = board.string(forType: .string) ?? ""
            insertText(curlyQuotes ? pasted.replacingOccurrences(of: "'", with: "\u{2019}") : pasted, replacementRange: selectedRange())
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

/// Promises data that never comes, so the clipboard cannot be saved. `delay` is how long it takes to say so.
private final class Broken: NSObject, NSPasteboardItemDataProvider {
    private let delay: Double
    init(delay: Double) { self.delay = delay }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        Thread.sleep(forTimeInterval: delay)
    }
}

/// `Proofly --paste-check [notice.png]`: replaces text in the app's own stubborn window, using a private pasteboard.
/// Needs no model and no permission. Do not type while it runs, because the window must stay in front.
@MainActor
enum PasteCheck {
    nonisolated(unsafe) static let board = NSPasteboard(name: .init("local.proofly.paste-check.\(getpid())"))

    static func run(_ controller: AppController, screenshot: String?) {
        Task {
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
            // Watch only this window, even if the app may read others, and ask no model. Launching sets both, so change them after that.
            controller.monitor.shouldWatch = { $0.processIdentifier == getpid() }
            controller.monitor.onPause = nil
            controller.monitor.start()
            print("Accessibility permission: \(AXIsProcessTrusted())")

            @MainActor func scenario(_ name: String, delay: Double?, typing: String = "", fix: String? = nil, broken: Double? = nil, wait: Double,
                                          field: String, clipboard: String, notice: Bool,
                                          afterOneSecond: (() -> Void)? = nil, then next: (() -> Void)? = nil) async {
                guard NSApp.isActive else { print("SKIP \(name): the window is not in front"); failures += 1; return }
                board.clearContents()
                let item = NSPasteboardItem(), provider = Broken(delay: broken ?? 0)
                item.setString("OLD", forType: .string)
                if broken != nil { item.setDataProvider(provider, forTypes: [.init("local.proofly.broken")]) }
                board.writeObjects([item])
                controller.popup.hide()
                text.string = "First.\n\(original)\nLast."
                text.setSelectedRange(NSRange(location: 12, length: 0))
                text.pasteDelay = delay
                text.typing = typing
                await sleep(0.7)  // the monitor has to see the field first
                guard let focused = FocusedField.current(pid: getpid()), let target = TextTarget.around(caret: 12, in: focused.text) else {
                    print("FAIL \(name): cannot read the window"); failures += 1; return
                }
                controller.replace(target, in: focused, with: fix ?? fixed)
                if let afterOneSecond { DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: afterOneSecond) }
                var shown = false
                let end = Date().addingTimeInterval(wait)
                while Date() < end {
                    shown = shown || controller.popup.suggestion?.notice != nil
                    await sleep(0.02)
                }
                let paragraph = text.string.dropFirst("First.\n".count).dropLast("\nLast.".count)
                let now = board.string(forType: .string) ?? "nothing"
                let stayed = controller.popup.suggestion?.notice != nil && controller.popup.isVisible
                let ok = paragraph == field && now == clipboard && shown == notice && stayed == notice
                print("\(ok ? "ok  " : "FAIL") \(name)\n       field: \(paragraph) | clipboard: \(now) | notice: \(!shown ? "no" : stayed ? "yes" : "vanished")")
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
                // The quit question must not be covered. Cancel it, as the user could.
                var covered = true
                let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
                    MainActor.assumeIsolated { covered = controller.popup.isVisible }
                    NSApp.stopModal(withCode: .alertThirdButtonReturn)
                }
                RunLoop.main.add(timer, forMode: .common)
                let ok = controller.applicationShouldTerminate(NSApp) == .terminateCancel && !covered && controller.popup.isVisible
                print("\(ok ? "ok  " : "FAIL") the notice makes way for the quit question and comes back"); if !ok { failures += 1 }
                window.makeKeyAndOrderFront(nil)
                if let screenshot { try? controller.popup.snapshot()?.write(to: URL(fileURLWithPath: screenshot)) }
                controller.popup.suggestion?.notice?.action()
            }
            let restored = board.string(forType: .string) == "OLD" && controller.popup.suggestion == nil
            print("\(restored ? "ok  " : "FAIL") Restore Previous Clipboard brings the old contents back"); if !restored { failures += 1 }
            await scenario("never pastes, user keeps typing", delay: nil, typing: "Oh", wait: 3.2, field: "Oh", clipboard: fixed, notice: true) {
                controller.restoreClipboard()
            }
            text.curlyQuotes = true
            await scenario("changes quotes when pasting", delay: 1.5, fix: "It's an apple.", wait: 2.8,
                           field: "It\u{2019}s an apple.", clipboard: "OLD", notice: false)
            text.curlyQuotes = false
            await scenario("pastes after 1 s, but the user has typed the suggestion", delay: 1, wait: 2.8, field: fixed + fixed, clipboard: "OLD", notice: false,
                           afterOneSecond: { text.insertText(fixed, replacementRange: text.selectedRange()) })
            // The user copies something else after a second, and types a second later.
            func copyThen(_ key: String) {
                board.clearContents()
                board.setString("COPIED", forType: .string)
                if !key.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { text.insertText(key, replacementRange: text.selectedRange()) } }
            }
            await scenario("never pastes, user copies something else and types", delay: nil, wait: 3, field: original + "!", clipboard: "COPIED", notice: true,
                           afterOneSecond: { copyThen("!") })
            await scenario("pastes after 1.5 s, but the user has copied something else", delay: 1.5, wait: 3, field: original + "COPIED", clipboard: "COPIED",
                           notice: true, afterOneSecond: { copyThen("") })
            await scenario("clipboard data takes 6 s, and the user types on", delay: 0, broken: 6, wait: 3.5, field: original + "!", clipboard: "OLD", notice: true,
                           afterOneSecond: { text.insertText("!", replacementRange: text.selectedRange()) })
            await scenario("clipboard cannot be saved, and the user types on", delay: 0, broken: 0, wait: 3, field: original + "!", clipboard: "OLD", notice: true,
                           afterOneSecond: { text.insertText("!", replacementRange: text.selectedRange()) }) {
                if let screenshot { try? controller.popup.snapshot()?.write(to: URL(fileURLWithPath: screenshot + ".failure.png")) }
                controller.popup.suggestion?.notice?.action()
            }
            let copied = board.string(forType: .string) == fixed && controller.popup.suggestion == nil
            print("\(copied ? "ok  " : "FAIL") Copy Suggestion copies it"); if !copied { failures += 1 }
            board.releaseGlobally()
            print(failures == 0 ? "PASS" : "\(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}
