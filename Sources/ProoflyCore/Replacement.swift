import Foundation

/// What `Replacement` needs from a text field in another app.
public protocol ReplaceableField {
    /// The whole text now, or nil if the app does not answer.
    func currentText() -> String?
    func selectedText() -> String?
    func select(_ range: NSRange) -> Bool
    func replaceSelection(with text: String) -> DirectResult
    /// Sends ⌘V to the app. Returns false if nothing was sent.
    func pressPaste() -> Bool
    var isInFront: Bool { get }
    /// The app has quit, so it cannot paste any more.
    var isGone: Bool { get }
}

public enum DirectResult { case accepted, refused, noAnswer }

/// Replaces a paragraph directly, or by pasting if the app ignores that.
///
/// macOS does not say whether an app has handled ⌘V. So after pasting, the clipboard gets its old contents back only once
/// the suggestion shows up in the field, the app quits, or the user asks for it. Until then the state is `waiting`.
/// Use it from one queue only.
public final class Replacement: @unchecked Sendable {
    public enum State { case replaced, waiting, failed }

    private let target: TextTarget
    private let replacement: String
    private let field: ReplaceableField
    private let clipboard: ClipboardLoan
    private let pause: (TimeInterval) -> Void
    private var before = ""
    private var expected = ""
    private var loan: Int?
    private var checksLeft = 30

    public init(of target: TextTarget, with replacement: String, in field: ReplaceableField, clipboard: ClipboardLoan,
                pause: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.target = target
        self.replacement = replacement
        self.field = field
        self.clipboard = clipboard
        self.pause = pause
    }

    /// Takes up to about 1.3 seconds. If it returns `waiting`, call `check` from time to time.
    public func start() -> State {
        guard let text = field.currentText(), let range = target.locate(in: text), field.select(range) else { return .failed }
        before = text
        expected = (text as NSString).replacingCharacters(in: range, with: replacement)

        let direct = field.replaceSelection(with: replacement)
        if appears(tries: direct == .refused ? 1 : 10) { return .replaced }
        // The app may still act on the request, so pasting as well could insert the text twice.
        guard direct != .noAnswer, let now = field.currentText() else { return .waiting }
        guard now == before else { return direct == .accepted ? .waiting : .failed }

        // Some apps ignore the call above. Paste instead, but only over exactly the original text.
        func ready() -> Bool { field.selectedText() == target.text && field.isInFront }
        guard field.select(range) else { return .failed }
        pause(0.06)
        guard ready(), let loan = clipboard.lend(replacement) else { return .failed }
        guard ready(), field.pressPaste() else {
            clipboard.giveBack(loan)  // nothing was sent, so nothing can paste it
            return .failed
        }
        self.loan = loan
        return appears(tries: 10) ? finish(.replaced) : .waiting
    }

    /// Looks again after `waiting`. While the clipboard is on loan it never gives up by itself.
    public func check() -> State {
        if appears(tries: 1) { return finish(.replaced) }
        if field.isGone { return finish(.failed) }
        if let loan { return clipboard.isActive(loan) ? .waiting : .failed }
        checksLeft -= 1
        return checksLeft > 0 ? .waiting : .failed
    }

    private func finish(_ state: State) -> State {
        if let loan { clipboard.giveBack(loan) }
        return state
    }

    private func appears(tries: Int) -> Bool {
        for attempt in 1...tries {
            guard let now = field.currentText() else { return false }  // each unanswered call takes a while, so look again later
            if Self.landed(replacement, over: target.text, before: before, expected: expected, now: now) { return true }
            if attempt < tries { pause(0.06) }
        }
        return false
    }

    /// Whether the replacement is in the field, even if the user has typed elsewhere in it since.
    private static func landed(_ replacement: String, over original: String, before: String, expected: String, now: String) -> Bool {
        if now == expected { return true }
        let wanted = count(replacement, in: expected)
        guard count(replacement, in: now) >= wanted else { return false }
        // If the original already contains the replacement, the original must also be gone.
        return wanted > count(replacement, in: before) || count(original, in: now) < count(original, in: before)
    }

    private static func count(_ text: String, in full: String) -> Int {
        let ns = full as NSString
        var found = 0, start = 0
        while start < ns.length {
            let range = ns.range(of: text, options: .literal, range: NSRange(location: start, length: ns.length - start))
            if range.location == NSNotFound { break }
            found += 1
            start = range.location + 1
        }
        return found
    }
}
