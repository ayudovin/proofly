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
/// the suggestion was read and shows up in the field, the app quits, or the user asks for it. Until then the state is `waiting`.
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

    /// Usually takes up to about 1.3 seconds, and 2 more if the clipboard cannot be read. If it returns `waiting`, call `check` from time to time.
    public func start() -> State {
        guard let text = field.currentText(), let range = target.locate(in: text), field.select(range) else { return .failed }
        before = text
        expected = (text as NSString).replacingCharacters(in: range, with: replacement)

        let direct = field.replaceSelection(with: replacement)
        if appears(tries: direct == .refused ? 1 : 10) { return .replaced }
        // The app may still act on the request, so pasting as well could insert the text twice.
        guard direct != .noAnswer, let now = field.currentText() else { return .waiting }
        guard now == before else {
            checksLeft = 5  // the app answers, so it will not take much longer
            return direct == .accepted ? .waiting : fail()
        }

        // Some apps ignore the call above. Paste instead, but only over exactly the original text.
        func ready() -> Bool { field.selectedText() == target.text && field.isInFront }
        // Saving the clipboard can take a while. The paragraph is not selected meanwhile, so that typing does not replace it.
        deselect()
        guard let saved = clipboard.save(), field.currentText() == before, field.select(range) else { return fail() }
        pause(0.06)
        guard ready(), let loan = clipboard.lend(replacement, keeping: saved) else { return fail() }
        guard ready(), field.pressPaste() else {
            clipboard.giveBack(loan)  // nothing was sent, so nothing can paste it
            return fail()
        }
        self.loan = loan
        return appears(tries: 10) ? finish(.replaced) : .waiting
    }

    /// Looks again after `waiting`. While the clipboard is on loan it never gives up by itself.
    public func check() -> State {
        if appears(tries: 1) { return finish(.replaced) }
        if field.isGone { return finish(.failed) }
        if let loan {
            if clipboard.isActive(loan) { return .waiting }
            // The user restored the clipboard or copied something else. Neither a key nor a late paste of that may replace the paragraph.
            // An app that hangs cannot move the caret yet, so try again for a while.
            checksLeft -= 1
            if field.selectedText() == nil, checksLeft > 0 { return .waiting }
            deselect()
            return .failed
        }
        checksLeft -= 1
        return checksLeft > 0 ? .waiting : fail()
    }

    /// Nothing is going to be pasted.
    private func fail() -> State {
        if appears(tries: 1) { return .replaced }  // directly, but late
        deselect()
        return .failed
    }

    /// Moves the caret behind the paragraph, so that the next key does not replace it.
    private func deselect() {
        guard field.selectedText() == target.text, let now = field.currentText(), let range = target.locate(in: now) else { return }
        _ = field.select(NSRange(location: NSMaxRange(range), length: 0))
    }

    private func finish(_ state: State) -> State {
        if let loan { clipboard.giveBack(loan) }
        return state
    }

    private func appears(tries: Int) -> Bool {
        for attempt in 1...tries {
            guard let now = field.currentText() else { return false }  // each unanswered call takes a while, so look again later
            if landed(now) { return true }
            if attempt < tries { pause(0.06) }
        }
        return false
    }

    private func landed(_ now: String) -> Bool {
        guard let loan else { return Self.landed(replacement, over: target.text, before: before, expected: expected, now: now) }
        // The user can also edit the paragraph into the suggestion. That is not the paste if nobody has read the clipboard.
        guard clipboard.wasRead(loan) || !clipboard.isActive(loan) else { return false }
        if Self.landed(replacement, over: target.text, before: before, expected: expected, now: now) { return true }
        // Some apps change quotes and spaces when pasting.
        let plain = Self.plain, before = plain(before), expected = plain(expected)
        return before != expected && Self.landed(plain(replacement), over: plain(target.text), before: before, expected: expected, now: plain(now))
    }

    private static func plain(_ text: String) -> String {
        var result = text
        for (from, to) in [("[\u{2018}\u{2019}]", "'"), ("[\u{201C}\u{201D}]", "\""), ("[\u{A0}\u{202F}]", " ")] {
            result = result.replacingOccurrences(of: from, with: to, options: .regularExpression)
        }
        return result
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
