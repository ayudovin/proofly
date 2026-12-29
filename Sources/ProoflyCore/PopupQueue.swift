/// The global shortcuts, with the IDs that macOS reports back.
public enum Shortcut: UInt32, CaseIterable, Sendable { case fix = 1, improve, dismiss }

/// Decides what the popup shows. Notices come first, one at a time, and stay until the user closes or uses them, because each may be
/// the only way to a suggestion or to the previous clipboard. A suggestion that arrives meanwhile waits.
public struct PopupQueue<Suggestion, Notice> {
    public private(set) var notices: [Notice] = []
    public private(set) var suggestion: Suggestion?

    public init() {}

    public var notice: Notice? { notices.first }

    /// The shortcuts to take from other apps: only those that do something now.
    public var shortcuts: Set<Shortcut> { notice != nil ? [.dismiss] : suggestion != nil ? Set(Shortcut.allCases) : [] }

    /// Pass nil once the suggestion is outdated, for example because the user typed.
    public mutating func set(_ suggestion: Suggestion?) { self.suggestion = suggestion }

    public mutating func add(_ notice: Notice, first: Bool = false) { notices.insert(notice, at: first ? 0 : notices.count) }

    public mutating func closeNotice() { if !notices.isEmpty { notices.removeFirst() } }

    public mutating func removeNotices(where outdated: (Notice) -> Bool) { notices.removeAll(where: outdated) }
}
