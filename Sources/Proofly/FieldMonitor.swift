import AppKit
import ProoflyCore

/// Watches the focused field and reports a paragraph once the user pauses typing.
/// Mutable state is touched on `queue` only.
final class FieldMonitor: @unchecked Sendable {
    static let queue = DispatchQueue(label: "proofly.accessibility", qos: .userInitiated)
    static let pause: TimeInterval = 0.8

    /// Both are called on the main thread.
    var onPause: ((FocusedField, TextTarget) -> Void)?
    var onChange: (() -> Void)?
    /// Called on the monitor's queue.
    var shouldWatch: ((NSRunningApplication) -> Bool)?

    private var timer: DispatchSourceTimer?
    private var last: FocusedField?
    private var lastTarget: TextTarget?
    private var changedAt = Date.distantPast
    private var pending = false
    private var prepared: Set<pid_t> = []

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: Self.queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(300), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        Self.queue.async { self.last = nil; self.lastTarget = nil; self.pending = false }
    }

    /// Treats the field's present text as already seen, so our own edit is not checked again.
    func acceptCurrentText(of field: FocusedField) {
        guard let now = FocusedField.current(pid: field.pid) else { return }
        last = now
        lastTarget = TextTarget.around(caret: now.caret, in: now.text)
        pending = false
    }

    private func tick() {
        guard let app = NSWorkspace.shared.frontmostApplication, shouldWatch?(app) ?? true else { return leave() }
        let pid = app.processIdentifier
        if prepared.insert(pid).inserted { FocusedField.requestAccess(pid: pid, bundleID: app.bundleIdentifier) }
        guard let field = FocusedField.current(pid: pid) else { return leave() }

        guard let previous = last, CFEqual(previous.element, field.element) else {
            // A newly focused field: wait until the user types in it.
            if last != nil { notifyChange() }
            last = field
            lastTarget = TextTarget.around(caret: field.caret, in: field.text)
            pending = false
            return
        }
        let target = TextTarget.around(caret: field.caret, in: field.text)
        last = field
        if field.text != previous.text {
            pending = true
            changedAt = Date()
            if target?.text != lastTarget?.text { notifyChange() }
            lastTarget = target
        } else if pending, Date().timeIntervalSince(changedAt) >= Self.pause {
            pending = false
            if let target { DispatchQueue.main.async { self.onPause?(field, target) } }
        }
    }

    private func leave() {
        guard last != nil else { return }
        last = nil; lastTarget = nil; pending = false
        notifyChange()
    }

    private func notifyChange() { DispatchQueue.main.async { self.onChange?() } }
}
