import AppKit

/// Puts a suggestion on the clipboard for one paste and keeps what the user had there until it is given back.
/// The saved contents stay in memory only. Everything written here is limited to this Mac and marked transient.
public final class ClipboardLoan: @unchecked Sendable {
    fileprivate typealias Item = [(type: NSPasteboard.PasteboardType, data: Data)]
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let board: NSPasteboard
    private let lock = NSLock()
    private var loan: Loan?

    /// What was on the clipboard, held in memory.
    public struct Saved: @unchecked Sendable {
        fileprivate let count: Int
        fileprivate let items: [Item]
    }

    private struct Loan {
        /// The pasteboard's change count after our write, so a later copy by anyone ends the loan.
        let id: Int
        let saved: [Item]
        let suggestion: Suggestion
    }

    /// Hands the suggestion over only when someone reads it. So we know that an app that has not read it cannot have pasted it.
    private final class Suggestion: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
        private let text: String
        private let lock = NSLock()
        private var read = false
        var wasRead: Bool { lock.withLock { read } }

        init(_ text: String) { self.text = text }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            lock.withLock { read = true }
            item.setString(text, forType: type)
        }
    }

    public init(_ board: NSPasteboard = .general) { self.board = board }

    /// True while the suggestion is on the clipboard and the user's own contents are only in memory.
    public var isActive: Bool { lock.withLock { current != nil } }
    public func isActive(_ id: Int) -> Bool { lock.withLock { current?.id == id } }
    /// Whether any app, which can also be a clipboard manager, has read the suggestion.
    public func wasRead(_ id: Int) -> Bool { lock.withLock { current?.id == id && current?.suggestion.wasRead == true } }

    /// Reads the clipboard before `lend`. Returns nil if its contents cannot be saved in full and in time, or are already saved for another paste.
    public func save(within timeout: TimeInterval = 2) -> Saved? {
        guard !isActive else { return nil }
        // An app can offer data and not deliver it. macOS then blocks the reading thread for up to two minutes, so use one that nobody needs.
        // It must not hold the lock either, which the main thread needs.
        final class Result: @unchecked Sendable { var saved: Saved? }
        let result = Result(), done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            result.saved = self.snapshot()
            done.signal()
        }
        return done.wait(timeout: .now() + timeout) == .success ? result.saved : nil
    }

    /// Returns nil, leaving the clipboard alone, if it has changed since it was saved.
    public func lend(_ text: String, keeping saved: Saved) -> Int? {
        lock.withLock {
            guard current == nil, board.changeCount == saved.count else { return nil }
            let suggestion = Suggestion(text), item = NSPasteboardItem()
            item.setDataProvider(suggestion, forTypes: [.string])
            let written = write([item])
            loan = Loan(id: board.changeCount, saved: saved.items, suggestion: suggestion)
            guard written else { restore(); return nil }
            return board.changeCount
        }
    }

    /// Puts the saved contents back, unless something newer is on the clipboard. Without an ID, ends any loan.
    public func giveBack(_ id: Int? = nil) {
        lock.withLock {
            guard let current, id == nil || id == current.id else { return }
            restore()
        }
    }

    /// Replaces the clipboard because the user asked for it.
    public func copy(_ text: String) {
        lock.withLock {
            loan = nil
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            _ = write([item])
        }
    }

    private var current: Loan? {
        if let loan, loan.id != board.changeCount { self.loan = nil }
        return loan
    }

    private func restore() {
        guard let loan else { return }
        let items = loan.saved.map { saved in
            let item = NSPasteboardItem()
            for (type, data) in saved { item.setData(data, forType: type) }
            return item
        }
        if write(items) {
            self.loan = nil
        } else {  // keep the contents so that the user can try again
            self.loan = Loan(id: board.changeCount, saved: loan.saved, suggestion: loan.suggestion)
        }
    }

    private func snapshot() -> Saved? {
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return nil }
        let count = board.changeCount
        guard let items = board.pasteboardItems else { return nil }
        if items.isEmpty, board.types?.isEmpty == false { return nil }
        var saved: [Item] = []
        for item in items {
            var copy: Item = []
            for type in item.types {
                guard let data = item.data(forType: type) else { return nil }
                copy.append((type, data))
            }
            saved.append(copy)
        }
        return Saved(count: count, items: saved)
    }

    private func write(_ items: [NSPasteboardItem]) -> Bool {
        for item in items where !item.types.contains(Self.transient) { item.setData(Data(), forType: Self.transient) }
        board.prepareForNewContents(with: .currentHostOnly)
        return items.isEmpty || board.writeObjects(items)
    }
}
