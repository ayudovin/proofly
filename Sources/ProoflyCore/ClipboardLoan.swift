import AppKit

/// Puts a suggestion on the clipboard for one paste and keeps what the user had there until it is given back.
/// The saved contents stay in memory only. Everything written here is limited to this Mac and marked transient.
public final class ClipboardLoan: @unchecked Sendable {
    private typealias Item = [(type: NSPasteboard.PasteboardType, data: Data)]
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private let board: NSPasteboard
    private let lock = NSLock()
    private var loan: Loan?

    private struct Loan {
        /// The pasteboard's change count after our write, so a later copy by anyone ends the loan.
        let id: Int
        let saved: [Item]
    }

    public init(_ board: NSPasteboard = .general) { self.board = board }

    /// True while the suggestion is on the clipboard and the user's own contents are only in memory.
    public var isActive: Bool { lock.withLock { current != nil } }
    public func isActive(_ id: Int) -> Bool { lock.withLock { current?.id == id } }

    /// Returns nil, leaving the clipboard alone, if its contents cannot be saved in full or are already saved for another paste.
    public func lend(_ text: String) -> Int? {
        lock.withLock {
            guard current == nil, let saved = snapshot() else { return nil }
            let written = write([[(.string, Data(text.utf8))]])
            loan = Loan(id: board.changeCount, saved: saved)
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
            _ = write([[(.string, Data(text.utf8))]])
        }
    }

    private var current: Loan? {
        if let loan, loan.id != board.changeCount { self.loan = nil }
        return loan
    }

    private func restore() {
        guard let saved = loan?.saved else { return }
        // If the write fails, keep the contents so that the user can try again.
        let written = write(saved)
        loan = written ? nil : Loan(id: board.changeCount, saved: saved)
    }

    private func snapshot() -> [Item]? {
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
        return board.changeCount == count ? saved : nil
    }

    private func write(_ items: [Item]) -> Bool {
        board.prepareForNewContents(with: .currentHostOnly)
        guard !items.isEmpty else { return true }
        return board.writeObjects(items.map { saved in
            let item = NSPasteboardItem()
            for (type, data) in saved { item.setData(data, forType: type) }
            if !saved.contains(where: { $0.type == Self.transient }) { item.setData(Data(), forType: Self.transient) }
            return item
        })
    }
}
