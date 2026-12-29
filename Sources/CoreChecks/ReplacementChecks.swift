import AppKit
import ProoflyCore

/// An app that acts on ⌘V when told to, on a clock that only moves when `Replacement` waits. So the checks are instant and exact.
private final class FakeApp: ReplaceableField {
    let board: NSPasteboard
    var text: String, selection = NSRange()
    var direct = DirectResult.accepted, directWorks = false
    var pasteDelay: Double?, typing = "", pasted: String?
    var isInFront = true, isGone = false, answers = true, sendsKeys = true, freezeOnPaste = false
    /// The moment our ⌘V is sent, to change something right before it.
    var beforePaste: () -> Void = {}
    private var clock = 0.0, pasteAt: Double?, selectedTextReads = 0

    init(_ text: String, _ board: NSPasteboard) { self.text = text; self.board = board }

    func wait(_ seconds: Double) {
        clock += seconds
        if let pasteAt, clock >= pasteAt {
            self.pasteAt = nil
            pasted = board.string(forType: .string)
            insert((pasted ?? "") + typing)
        }
    }
    func insert(_ new: String) {
        text = (text as NSString).replacingCharacters(in: selection, with: new)
        selection = NSRange(location: selection.location + new.utf16.count, length: 0)
    }
    func currentText() -> String? { answers ? text : nil }
    func selectedText() -> String? {
        selectedTextReads += 1
        if selectedTextReads == 2 { beforePaste() }
        return (text as NSString).substring(with: selection)
    }
    func select(_ range: NSRange) -> Bool { selection = range; return true }
    func replaceSelection(with new: String) -> DirectResult {
        if directWorks { insert(new + typing) }
        return direct
    }
    func pressPaste() -> Bool {
        if sendsKeys, let pasteDelay { pasteAt = clock + pasteDelay }
        if freezeOnPaste { answers = false }
        return sendsKeys
    }
}

func checkReplacement() {
    let board = NSPasteboard(name: .init("local.proofly.checks.\(getpid())"))
    defer { board.releaseGlobally() }
    let custom = NSPasteboard.PasteboardType("local.proofly.custom"), transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    let old = "I has a apple.", new = "I have an apple."

    func fill() {
        board.clearContents()
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setString("OLD", forType: .string)
        first.setData(Data([0, 1, 2]), forType: custom)
        second.setString("SECOND", forType: .string)
        board.writeObjects([first, second])
    }
    var hasOld: Bool {
        let items = board.pasteboardItems ?? []
        return items.map { $0.string(forType: .string) } == ["OLD", "SECOND"] && items[0].data(forType: custom) == Data([0, 1, 2])
    }
    var hasNew: Bool { board.string(forType: .string) == new && board.types?.contains(transient) == true }
    func setUp(_ text: String = "First.\n\(old)\nLast.", from: String = old, to: String = new) -> (FakeApp, ClipboardLoan, Replacement) {
        fill()
        let app = FakeApp(text, board), clipboard = ClipboardLoan(board)
        let target = TextTarget.around(caret: (text as NSString).range(of: from).location, in: text)!
        return (app, clipboard, Replacement(of: target, with: to, in: app, clipboard: clipboard, pause: app.wait))
    }
    func poll(_ replacement: Replacement, _ app: FakeApp, seconds: Double) -> Replacement.State {
        var state = Replacement.State.waiting, left = seconds
        while state == .waiting, left > 0 { app.wait(0.3); left -= 0.3; state = replacement.check() }
        return state
    }

    // Direct replacement.
    var (app, clipboard, job) = setUp()
    app.directWorks = true
    app.typing = " It is red."
    var count = board.changeCount
    check("direct: succeeds while the user keeps typing", job.start() == .replaced && app.text == "First.\n\(new) It is red.\nLast.")
    check("direct: leaves the clipboard alone", board.changeCount == count)
    (app, clipboard, job) = setUp()
    app.direct = .noAnswer
    count = board.changeCount
    check("no answer: waits and does not paste as well", job.start() == .waiting && board.changeCount == count)
    app.insert(new)
    check("no answer: notices a late replacement", job.check() == .replaced)
    (app, clipboard, job) = setUp()
    app.direct = .noAnswer
    check("no answer: gives up without touching the clipboard", job.start() == .waiting && poll(job, app, seconds: 60) == .failed && hasOld)

    // Pasting.
    for delay in [0.0, 0.5, 1, 5, 600] {
        (app, clipboard, job) = setUp()
        app.pasteDelay = delay
        app.typing = " It is red."
        var state = job.start()
        if state == .waiting { state = poll(job, app, seconds: 700) }
        check("paste after \(delay) s: gets the suggestion, then the clipboard is restored",
              state == .replaced && app.pasted == new && app.text == "First.\n\(new) It is red.\nLast." && hasOld && !clipboard.isActive)
    }
    (app, clipboard, job) = setUp()
    check("never pastes: keeps waiting with a transient suggestion on the clipboard",
          job.start() == .waiting && poll(job, app, seconds: 3600) == .waiting && hasNew && clipboard.isActive)
    let second = Replacement(of: TextTarget.around(caret: 8, in: app.text)!, with: "Other", in: app, clipboard: clipboard, pause: app.wait)
    check("never pastes: a second paste does not take the clipboard", second.start() == .failed && hasNew && clipboard.isActive)
    clipboard.giveBack()
    check("never pastes: restores every item and type on request", hasOld && !clipboard.isActive && job.check() == .failed)
    // An abandoned paste must not end a later loan.
    let loan = clipboard.lend("Later")
    app.text = "First.\n\(new)\nLast."
    check("an old paste does not end a newer loan", job.check() == .replaced && loan.map(clipboard.isActive) == true)

    (app, clipboard, job) = setUp()
    _ = job.start()
    app.insert("typed over it")
    check("typing over the paragraph is not taken for the paste", job.check() == .waiting && hasNew)
    app.isGone = true
    check("restores once the app has quit", job.check() == .failed && hasOld)
    (app, clipboard, job) = setUp()
    _ = job.start()
    board.clearContents()
    board.setString("COPIED LATER", forType: .string)
    check("keeps what the user copied meanwhile", job.check() == .failed && !clipboard.isActive && board.string(forType: .string) == "COPIED LATER")
    clipboard.giveBack()
    check("does not restore over a newer copy", board.string(forType: .string) == "COPIED LATER")
    (app, clipboard, job) = setUp()
    app.sendsKeys = false
    check("restores if ⌘V cannot be sent", job.start() == .failed && hasOld)
    (app, clipboard, job) = setUp()
    app.beforePaste = { [unowned app] in app.selection = NSRange(location: 0, length: 0) }
    app.pasteDelay = 0
    check("restores and does not paste if the selection moves", job.start() == .failed && hasOld && app.pasted == nil)
    (app, clipboard, job) = setUp()
    app.isInFront = false
    count = board.changeCount
    check("does not touch the clipboard if the app is not in front", job.start() == .failed && board.changeCount == count)

    (app, clipboard, job) = setUp()
    app.pasteDelay = 5
    app.freezeOnPaste = true
    check("app that hangs on ⌘V: keeps the suggestion on the clipboard", job.start() == .waiting && job.check() == .waiting && hasNew)
    app.answers = true
    check("and restores once it recovers", poll(job, app, seconds: 10) == .replaced && app.pasted == new && hasOld)

    // The original contains the suggestion, or it is already elsewhere in the field.
    (app, clipboard, job) = setUp("Hello my friend .", from: "Hello my friend .", to: "Hello my friend")
    check("a suggestion inside the original does not count as pasted", job.start() == .waiting)
    app.insert("Hello my friend, and more")
    check("and is found once the original is gone", job.check() == .replaced && hasOld)
    (app, clipboard, job) = setUp("\(new)\n\(old)")
    check("a suggestion elsewhere in the field does not count as pasted", job.start() == .waiting && hasNew)

    // Contents that cannot be saved.
    final class Broken: NSObject, NSPasteboardItemDataProvider {
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {}
    }
    (app, clipboard, job) = setUp()
    let broken = Broken(), item = NSPasteboardItem()
    item.setString("OLD", forType: .string)
    item.setDataProvider(broken, forTypes: [custom])
    board.clearContents()
    board.writeObjects([item])
    count = board.changeCount
    check("leaves a clipboard alone that cannot be saved in full", job.start() == .failed && board.changeCount == count)
    board.clearContents()
    check("an empty clipboard comes back empty", clipboard.lend(new) != nil && hasNew)
    clipboard.giveBack()
    check("after giving it back", board.pasteboardItems?.isEmpty == true)
    clipboard.copy(new)
    check("copying on request is transient", hasNew && !clipboard.isActive)
}
