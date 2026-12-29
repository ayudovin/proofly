import AppKit
import ProoflyCore

/// An app that acts on ⌘V when told to, on a clock that only moves when `Replacement` waits. So the checks are instant and exact.
private final class FakeApp: ReplaceableField {
    let board: NSPasteboard
    var text: String, selection = NSRange()
    var direct = DirectResult.accepted, directWorks = false
    var pasteDelay: Double?, typing = "", pasted: String?
    var isInFront = true, isGone = false, answers = true, sendsKeys = true, freezeOnPaste = false
    /// What the app makes of pasted text.
    var convert: (String) -> String = { $0 }
    /// The moment our ⌘V is sent, to change something right before it.
    var beforePaste: () -> Void = {}
    var afterDirect: () -> Void = {}
    /// The moment the caret is moved behind the paragraph, before the clipboard is saved.
    var whileSaving: () -> Void = {}
    private var clock = 0.0, pasteAt: Double?, selectedTextReads = 0

    init(_ text: String, _ board: NSPasteboard) { self.text = text; self.board = board }

    func wait(_ seconds: Double) {
        clock += seconds
        if let pasteAt, clock >= pasteAt {
            self.pasteAt = nil
            pasted = board.string(forType: .string)
            insert(convert(pasted ?? "") + typing)
        }
    }
    func insert(_ new: String) {
        text = (text as NSString).replacingCharacters(in: selection, with: new)
        selection = NSRange(location: selection.location + new.utf16.count, length: 0)
    }
    func currentText() -> String? { answers ? text : nil }
    func selectedText() -> String? {
        guard answers else { return nil }
        selectedTextReads += 1
        if selectedTextReads == 3 { beforePaste() }
        return (text as NSString).substring(with: selection)
    }
    func select(_ range: NSRange) -> Bool {
        selection = range
        if range.length == 0 { whileSaving(); whileSaving = {} }
        return true
    }
    func replaceSelection(with new: String) -> DirectResult {
        if directWorks { insert(new + typing) }
        afterDirect()
        return direct
    }
    func pressPaste() -> Bool {
        if sendsKeys, let pasteDelay { pasteAt = clock + pasteDelay }
        if freezeOnPaste { answers = false }
        return sendsKeys
    }
}

private extension ClipboardLoan {
    func lend(_ text: String) -> Int? { save().flatMap { lend(text, keeping: $0) } }
}

/// Records how the block writes to pasteboards: the options of every new contents, or nil for `clearContents`, which has none.
private func recordWrites(_ block: () -> Void) -> [UInt?] {
    typealias Prepare = @convention(c) (NSPasteboard, Selector, UInt) -> Int
    typealias Clear = @convention(c) (NSPasteboard, Selector) -> Int
    let prepareName = NSSelectorFromString("prepareForNewContentsWithOptions:"), clearName = NSSelectorFromString("clearContents")
    let prepare = class_getInstanceMethod(NSPasteboard.self, prepareName)!, clear = class_getInstanceMethod(NSPasteboard.self, clearName)!
    let oldPrepare = method_getImplementation(prepare), oldClear = method_getImplementation(clear)
    var writes: [UInt?] = []
    let newPrepare: @convention(block) (NSPasteboard, UInt) -> Int = { board, options in
        writes.append(options)
        return unsafeBitCast(oldPrepare, to: Prepare.self)(board, prepareName, options)
    }
    let newClear: @convention(block) (NSPasteboard) -> Int = { board in
        writes.append(nil)
        return unsafeBitCast(oldClear, to: Clear.self)(board, clearName)
    }
    method_setImplementation(prepare, imp_implementationWithBlock(newPrepare))
    method_setImplementation(clear, imp_implementationWithBlock(newClear))
    block()
    method_setImplementation(prepare, oldPrepare)
    method_setImplementation(clear, oldClear)
    return writes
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
    (app, clipboard, job) = setUp("Hello my friend .", from: "Hello my friend .", to: "Hello my friend")
    app.pasteDelay = 5
    app.typing = ", and more"
    check("and is found once it was pasted", job.start() == .waiting && poll(job, app, seconds: 10) == .replaced && hasOld)
    (app, clipboard, job) = setUp("\(new)\n\(old)")
    check("a suggestion elsewhere in the field does not count as pasted", job.start() == .waiting && hasNew)

    // The user edits the paragraph into the suggestion before a late paste.
    for (from, to) in [("Thanks for your help !", "Thanks for your help"), (old, new)] {
        (app, clipboard, job) = setUp("First.\n\(from)\nLast.", from: from, to: to)
        app.pasteDelay = 5
        var state = job.start()
        app.insert(to)
        check("editing into \"\(to)\" is not taken for the paste", state == .waiting && job.check() == .waiting && clipboard.isActive)
        state = poll(job, app, seconds: 10)
        check("and the late paste gets the suggestion", state == .replaced && app.pasted == to && hasOld)
    }

    // The app changes the text when pasting.
    let plain = "It's \"fine\" by me."
    for (name, changed) in [("curly quotes", "It\u{2019}s \u{201C}fine\u{201D} by me."), ("no-break spaces", "It's\u{A0}\"fine\" by\u{A0}me.")] {
        (app, clipboard, job) = setUp("Its \"fine\" by me.", from: "Its \"fine\" by me.", to: plain)
        app.convert = { _ in changed }
        app.pasteDelay = 1
        check("recognises a paste with \(name)", job.start() == .waiting && poll(job, app, seconds: 10) == .replaced && hasOld)
    }
    (app, clipboard, job) = setUp("It\u{2019}s fine by me.", from: "It\u{2019}s fine by me.", to: "It's fine by me.")
    _ = job.start()
    _ = board.string(forType: .string)  // a clipboard manager
    check("an untouched original is not taken for a paste with other quotes", job.check() == .waiting && clipboard.isActive)

    // Failures leave no selection that the next key would replace.
    var caretBehind: Bool { app.selection == NSRange(location: 21, length: 0) }
    (app, clipboard, job) = setUp()
    app.isInFront = false
    check("deselects after a failure", job.start() == .failed && caretBehind)
    (app, clipboard, job) = setUp()
    _ = job.start()
    check("keeps the selection while the app may still paste", app.selection.length == old.utf16.count)
    clipboard.giveBack()
    check("deselects once the user restores the clipboard", job.check() == .failed && caretBehind)
    (app, clipboard, job) = setUp()
    app.afterDirect = { [unowned app] in app.insert("typed") }
    check("typing before the paste: fails within two seconds", job.start() == .waiting && poll(job, app, seconds: 2) == .failed && hasOld)
    (app, clipboard, job) = setUp()
    app.beforePaste = { [unowned app] in app.insert(new) }
    check("notices a direct replacement that lands just before pasting", job.start() == .replaced && hasOld)

    // The user copies something else while the app may still paste.
    func copyLater() {
        board.clearContents()
        board.setString("COPIED LATER", forType: .string)
    }
    (app, clipboard, job) = setUp()
    _ = job.start()
    copyLater()
    var ended = job.check()
    app.insert("!")
    check("never pastes, user copies: the next key does not replace the paragraph", ended == .failed && app.text == "First.\n\(old)!\nLast.")
    (app, clipboard, job) = setUp()
    app.pasteDelay = 5
    _ = job.start()
    copyLater()
    ended = job.check()
    app.wait(10)
    check("pastes after the user copied: keeps the paragraph and never gets the old contents",
          ended == .failed && app.text == "First.\n\(old)COPIED LATER\nLast." && board.string(forType: .string) == "COPIED LATER")
    (app, clipboard, job) = setUp()
    app.freezeOnPaste = true
    _ = job.start()
    copyLater()
    check("app hangs, user copies: waits for the app", job.check() == .waiting)
    app.answers = true
    check("and deselects once it recovers", job.check() == .failed && caretBehind)
    (app, clipboard, job) = setUp()
    app.freezeOnPaste = true
    _ = job.start()
    copyLater()
    check("and gives up if it never does", poll(job, app, seconds: 60) == .failed)
    (app, clipboard, job) = setUp()
    _ = job.start()
    app.selection = NSRange(location: 3, length: 2)
    copyLater()
    check("leaves another selection alone", job.check() == .failed && app.selection == NSRange(location: 3, length: 2))

    // This Mac only.
    fill()
    let writes = recordWrites {
        let clipboard = ClipboardLoan(board)
        let loan = clipboard.lend(new)
        clipboard.giveBack(loan)
        clipboard.copy(new)
    }
    check("lending, giving back and copying stay on this Mac", writes == Array(repeating: NSPasteboard.ContentsOptions.currentHostOnly.rawValue, count: 3))

    // Another app delivers its data slowly.
    final class Slow: NSObject, NSPasteboardItemDataProvider {
        let asked = DispatchSemaphore(value: 0), deliver = DispatchSemaphore(value: 0)
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            asked.signal()
            _ = deliver.wait(timeout: .now() + 2)
            item.setString("OLD", forType: type)
        }
    }
    let slow = Slow(), slowItem = NSPasteboardItem(), slowLoan = ClipboardLoan(board), lent = DispatchSemaphore(value: 0)
    slowItem.setDataProvider(slow, forTypes: [.string])
    board.clearContents()
    board.writeObjects([slowItem])
    DispatchQueue.global().async { _ = slowLoan.lend(new); lent.signal() }
    let asked = slow.asked.wait(timeout: .now() + 2) == .success, started = Date()
    _ = slowLoan.isActive
    let waited = Date().timeIntervalSince(started)
    slow.deliver.signal()
    lent.wait()
    check("slow clipboard data does not block the menu", asked && waited < 0.2 && slowLoan.isActive)
    slowLoan.giveBack()

    // Another app offers data and never delivers it.
    final class Stuck: NSObject, NSPasteboardItemDataProvider {
        let release = DispatchSemaphore(value: 0)
        var asked: () -> Void = {}
        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            asked()
            _ = release.wait(timeout: .now() + 6)
        }
    }
    for typed in ["", "!"] {
        (app, clipboard, job) = setUp()
        let stuck = Stuck(), stuckItem = NSPasteboardItem()
        var selected = true
        stuck.asked = { [app] in
            selected = app.selection.length > 0
            if !typed.isEmpty { app.insert(typed) }
        }
        stuckItem.setDataProvider(stuck, forTypes: [.string])
        board.clearContents()
        board.writeObjects([stuckItem])
        count = board.changeCount
        let started = Date(), state = job.start(), took = Date().timeIntervalSince(started)
        check("data that never comes\(typed.isEmpty ? "" : ", user types"): fails within three seconds", state == .failed && took < 3)
        check("and changes neither the clipboard nor the paragraph", board.changeCount == count && !selected && app.text == "First.\n\(old)\(typed)\nLast.")
        clipboard.copy(new)
        check("and the suggestion can be copied meanwhile", Date().timeIntervalSince(started) < 3.5 && hasNew)
        stuck.release.signal()
    }
    (app, clipboard, job) = setUp()
    app.pasteDelay = 0
    app.whileSaving = { [unowned app] in app.insert("!") }
    count = board.changeCount
    check("does not paste if the user types while the clipboard is saved",
          job.start() == .failed && app.pasted == nil && board.changeCount == count && app.text == "First.\n\(old)!\nLast.")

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
