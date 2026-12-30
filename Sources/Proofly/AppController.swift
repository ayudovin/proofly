import AppKit
import ServiceManagement
import SwiftUI
import ProoflyCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let engine = Engine()
    let monitor = FieldMonitor()
    let popup = Popup()
    let hotKeys = HotKeys()
    let clipboard: ClipboardLoan
    private let permission: TextPermission
    private let updates = Updates()
    private var statusItem: NSStatusItem?
    private var work: Task<Void, Never>?
    private var current: (field: FocusedField, target: TextTarget)?
    private var replacing = false
    private var dismissed: Set<String> = []
    private var cache: [String: (fix: String?, improved: String?)] = [:]
    private var status = "Starting the model…"
    var lastApp: NSRunningApplication?
    private var tryWindow: NSWindow?
    let setup: SetupState
    private var setupWindow: NSWindow?
    private(set) var tryText: NSTextView?

    init(clipboard: ClipboardLoan = ClipboardLoan(), permission: TextPermission = .system) {
        self.clipboard = clipboard
        self.permission = permission
        setup = SetupState(permission: permission)
        super.init()
        setup.openApps = { [weak self] in self?.openApps ?? [] }
        let own = ProcessInfo.processInfo.processIdentifier
        monitor.shouldWatch = { app in
            // Our own window works without the permission; everything else needs it.
            app.processIdentifier == own || (!AppController.isSkipped(app.bundleIdentifier) && permission.covers(app.bundleIdentifier))
        }
    }

    private var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    nonisolated static func isSkipped(_ bundleID: String?) -> Bool {
        AppChoices.isSkipped(bundleID, choices: UserDefaults.standard.dictionary(forKey: "apps") as? [String: Bool] ?? [:])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        popup.apply = { [weak self] in self?.apply($0) }
        popup.dismiss = { [weak self] in self?.dismiss() }
        popup.shortcutsChanged = { [weak self] in self?.hotKeys.enable($0) }
        popup.showWaiting = { [weak self] in self?.show($0) }
        hotKeys.handler = { [weak self] action in
            MainActor.assumeIsolated {
                switch action {
                case .fix: self?.apply(.fix)
                case .improve: self?.apply(.improve)
                case .dismiss: self?.dismiss()
                }
            }
        }
        monitor.onChange = { [weak self] in MainActor.assumeIsolated { self?.reset() } }
        monitor.onPause = { [weak self] field, target in MainActor.assumeIsolated { self?.check(field, target) } }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        lastApp = NSWorkspace.shared.frontmostApplication
        if CommandLine.arguments.contains("--paste-check") { return }  // starts only what it needs
        if !CommandLine.arguments.contains("--e2e"), AppPlace.isTemporary(Bundle.main.bundleURL), !continuesInTemporaryPlace() { return NSApp.terminate(nil) }
        if enabled { resume() }
        setup.modelReady = { [weak self] in
            guard let self, self.enabled else { return }
            self.resume()
        }
        if CommandLine.arguments.contains("--e2e") { return }
        if !setup.isComplete { showSetup() }
        updates?.start()
    }

    /// Before anything else starts, so that nobody sets up a copy that is about to go away.
    private func continuesInTemporaryPlace() -> Bool {
        let alert = NSAlert()
        alert.messageText = AppPlace.warningTitle
        alert.informativeText = AppPlace.warning
        alert.addButton(withTitle: "Quit Proofly")
        alert.addButton(withTitle: "Continue Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// The saved clipboard is only in memory, so quitting must not drop it silently.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard clipboard.isActive else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Restore your previous clipboard?"
        alert.informativeText = "The suggestion is still on the clipboard because Proofly couldn't confirm that the app pasted it. Proofly forgets your previous clipboard when it quits."
        alert.addButton(withTitle: "Restore and Quit")
        alert.addButton(withTitle: "Quit Without Restoring")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        popup.isPaused = true
        defer { popup.isPaused = false }
        switch alert.runModal() {
        case .alertFirstButtonReturn: clipboard.giveBack(); return .terminateNow
        case .alertSecondButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let done = DispatchSemaphore(value: 0)
        let engine = engine
        // An update replaces the app and opens the new version as soon as this one is gone, so the server has to be gone first.
        Task.detached { await engine.quit(); done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }

    // MARK: Checking

    private func resume() {
        monitor.start()
        guard Engine.hasModel else { status = "Setup is not finished"; return }
        status = "Starting the model…"
        Task {
            do { try await engine.start(); status = "Ready" } catch { status = error.localizedDescription }
        }
    }

    private func check(_ field: FocusedField, _ target: TextTarget) {
        reset()
        guard enabled, Engine.hasModel, !dismissed.contains(target.text), let language = Language.detect(target.text) else { return }
        current = (field, target)
        if let known = cache[target.text] {
            show(Suggestion(original: target.text, fix: known.fix, improved: known.improved))
            return
        }
        work = Task {
            do {
                var suggestion = Suggestion(original: target.text)
                let fix = try await engine.check(target.text, kind: .fix, language: language)
                try Task.checkCancellation()
                if let fix, fix != target.text {
                    suggestion.fix = fix
                    suggestion.loadingImproved = true
                    show(suggestion)
                }
                let improved = try await engine.check(target.text, kind: .improve, language: language)
                try Task.checkCancellation()
                suggestion.loadingImproved = false
                if let improved, improved != target.text, improved != fix { suggestion.improved = improved }
                if cache.count > 200 { cache.removeAll() }
                cache[target.text] = (suggestion.fix, suggestion.improved)
                show(suggestion)
                status = "Ready"
            } catch {
                guard !Task.isCancelled else { return }
                status = error.localizedDescription
                popup.hideSuggestion()
            }
        }
    }

    private func show(_ suggestion: Suggestion) {
        guard let current else { return }
        guard suggestion.fix != nil || suggestion.improved != nil else { popup.hideSuggestion(); return }
        FieldMonitor.queue.async { [weak self] in
            let end = max(NSMaxRange(current.target.range) - 1, 0)
            let anchor = current.field.bounds(of: NSRange(location: end, length: 1))
            DispatchQueue.main.async {
                guard let self, self.current?.target == current.target else { return }
                self.popup.show(suggestion, near: anchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero))
            }
        }
    }

    private func reset() {
        work?.cancel()
        work = nil
        current = nil
        popup.hideSuggestion()
    }

    func apply(_ kind: CheckKind) {
        guard let current, let suggestion = popup.suggestion,
              let text = kind == .fix ? suggestion.fix : suggestion.improved else { return }
        replace(current.target, in: current.field, with: text)
    }

    // MARK: Replacing

    func replace(_ target: TextTarget, in field: FocusedField, with text: String) {
        guard !replacing else { return }
        replacing = true
        work?.cancel()
        hotKeys.enable([])
        let replacement = Replacement(of: target, with: text, in: field, clipboard: clipboard)
        FieldMonitor.queue.async { [weak self, monitor] in
            let state = replacement.start()
            if state == .replaced { monitor.acceptCurrentText(of: field) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.replacing = false
                switch state {
                case .replaced: self.reset()
                case .waiting: self.reset(); self.follow(replacement, in: field, text: text, checks: 1)
                case .failed: self.reset(); self.showFailure(text)
                }
            }
        }
    }

    /// Keeps looking for a replacement that the app has not shown yet. After about 1.5 seconds, tells the user where the clipboard is.
    private func follow(_ replacement: Replacement, in field: FocusedField, text: String, checks: Int, notified: Bool = false) {
        FieldMonitor.queue.asyncAfter(deadline: .now() + 0.3) { [weak self, monitor, clipboard] in
            // Later, ask the app less often. But notice quickly when the user copies something else, because the paragraph is still selected.
            let skip = checks > 60 && checks % 3 != 0 && clipboard.isActive
            let state = skip ? .waiting : replacement.check()
            if state == .replaced { monitor.acceptCurrentText(of: field) }
            DispatchQueue.main.async {
                guard let self else { return }
                if !self.clipboard.isActive { self.popup.removeRestoreNotice() }
                switch state {
                case .replaced: break
                case .waiting:
                    let notify = checks == 5 && self.clipboard.isActive
                    if notify { self.showClipboardNotice() }
                    self.follow(replacement, in: field, text: text, checks: checks + 1, notified: notified || notify)
                case .failed:
                    if !notified { self.showFailure(text) }
                }
            }
        }
    }

    private func showFailure(_ text: String) {
        popup.show(Notice(message: "Couldn't confirm the replacement. If the text hasn't changed, copy the suggestion and paste it yourself. "
                              + "Copying it replaces what is on your clipboard.",
                          button: "Copy Suggestion") { [weak self] in
            guard let self else { return }
            if self.clipboard.isActive { return self.showClipboardNotice() }
            self.clipboard.copy(text)
            self.popup.closeNotice()
        })
        // Copying now would drop the clipboard saved for an earlier paste, so offer that one back first.
        if clipboard.isActive { showClipboardNotice() }
    }

    private func showClipboardNotice() {
        popup.show(Notice(message: "The suggestion is still on the clipboard because Proofly couldn't confirm that the app pasted it. Your previous clipboard is saved. "
                              + "If the app may still paste, wait: after you restore, the app would paste your previous clipboard instead.",
                          button: "Restore Previous Clipboard", restores: true) { [weak self] in self?.restoreClipboard() })
    }

    @objc func restoreClipboard() {
        clipboard.giveBack()
        if !clipboard.isActive { popup.removeRestoreNotice() }
    }

    private func dismiss() {
        // A suggestion that waits behind the notice has not been seen, so it is not dismissed with it.
        if popup.suggestion?.notice != nil { popup.closeNotice(); return }
        if let current { dismissed.insert(current.target.text) }
        reset()
    }

    // MARK: Menu

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastApp = app
    }

    private func buildMenus() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.badge.checkmark", accessibilityDescription: "Proofly")
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item

        // An accessory app still needs an Edit menu for ⌘C, ⌘V and ⌘Z in its own window.
        let main = NSMenu(), edit = NSMenu(title: "Edit"), editItem = NSMenuItem()
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(NSMenuItem()); main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false, target: AnyObject? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = target ?? self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        add(enabled ? status : "Off", nil)
        if !setup.isComplete { add("Finish Setup…", #selector(showSetup)) }
        if clipboard.isActive { add("Restore Previous Clipboard", #selector(restoreClipboard)) }
        menu.addItem(.separator())
        add("Check Text", #selector(toggleEnabled), on: enabled)
        if let app = lastApp, let id = app.bundleIdentifier {
            add("Check in \(app.localizedName ?? id)", #selector(toggleApp), on: !Self.isSkipped(id))
            // Otherwise the item above looks on while nothing happens.
            if permission.access() == .chosenApps, !Self.isSkipped(id), !permission.covers(id) {
                add("Allow in \(app.localizedName ?? id)…", #selector(allowLastApp))
            }
        }
        add("Launch at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("Try It Out…", #selector(showTryWindow))
        if let updates {
            for item in updates.menuItems { add(item.title, updates.selector(for: item), on: item.isOn, target: updates) }
            menu.addItem(.separator())
        }
        let quit = NSMenuItem(title: "Quit Proofly", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        if enabled { resume() } else {
            monitor.stop(); reset()
            Task { await engine.stop() }
        }
    }

    @objc private func toggleApp() {
        guard let id = lastApp?.bundleIdentifier else { return }
        var choices = UserDefaults.standard.dictionary(forKey: "apps") as? [String: Bool] ?? [:]
        choices[id] = Self.isSkipped(id)
        UserDefaults.standard.set(choices, forKey: "apps")
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    private var openApps: [AccessStatus.App] {
        let own = ProcessInfo.processInfo.processIdentifier
        let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
        return ([lastApp].compactMap { $0 } + regular).compactMap(statusApp).filter { !Self.isSkipped($0.id) }
    }

    private func statusApp(_ app: NSRunningApplication) -> AccessStatus.App? {
        app.bundleIdentifier.map { AccessStatus.App(id: $0, name: app.localizedName ?? $0) }
    }

    @objc private func showSetup() { openSetup(for: nil) }
    @objc private func allowLastApp() { openSetup(for: lastApp.flatMap(statusApp)) }

    private func openSetup(for app: AccessStatus.App?) {
        setup.wanted = app
        if setupWindow == nil {
            let view = SetupView(state: setup, tryIt: { [weak self] in self?.showTryWindow() }, close: { [weak self] in self?.setupWindow?.close() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable]
            window.title = "Proofly Setup"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            setupWindow = window
        }
        setup.watch()
        NSApp.activate(ignoringOtherApps: true)
        setupWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { setup.unwatch(); setup.wanted = nil }

    @objc func showTryWindow() {
        if tryWindow == nil {
            let scroll = NSTextView.scrollableTextView()
            let text = scroll.documentView as! NSTextView
            text.font = .systemFont(ofSize: 15)
            text.isRichText = false
            text.allowsUndo = true
            text.textContainerInset = NSSize(width: 12, height: 12)
            text.setAccessibilityLabel("Sample text")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 300),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Proofly: Type Something in English"
            window.contentView = scroll
            window.isReleasedWhenClosed = false
            window.center()
            tryWindow = window
            tryText = text
        }
        NSApp.activate(ignoringOtherApps: true)
        tryWindow?.makeKeyAndOrderFront(nil)
        tryWindow?.makeFirstResponder(tryText)
    }
}
