import AppKit
import ServiceManagement
import SwiftUI
import ProoflyCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    /// Code, shells and secrets: suggestions there are noise or a privacy risk.
    nonisolated static let skippedByDefault: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4",
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.bitwarden.desktop",
        "com.apple.Spotlight", "com.raycast.macos",
    ]

    let engine = Engine()
    let monitor = FieldMonitor()
    let popup = Popup()
    let hotKeys = HotKeys()
    private var statusItem: NSStatusItem?
    private var work: Task<Void, Never>?
    private var current: (field: FocusedField, target: TextTarget)?
    private var dismissed: Set<String> = []
    private var cache: [String: (fix: String?, improved: String?)] = [:]
    private var status = "Starting the model…"
    private var lastApp: NSRunningApplication?
    private var tryWindow: NSWindow?
    let setup = SetupState()
    private var setupWindow: NSWindow?
    private(set) var tryText: NSTextView?

    private var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    nonisolated static func isSkipped(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        let choices = UserDefaults.standard.dictionary(forKey: "apps") as? [String: Bool] ?? [:]
        return !(choices[bundleID] ?? !skippedByDefault.contains(bundleID))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        popup.apply = { [weak self] in self?.apply($0) }
        popup.dismiss = { [weak self] in self?.dismiss() }
        hotKeys.handler = { [weak self] action in
            MainActor.assumeIsolated {
                switch action {
                case .fix: self?.apply(.fix)
                case .improve: self?.apply(.improve)
                case .dismiss: self?.dismiss()
                }
            }
        }
        let own = ProcessInfo.processInfo.processIdentifier
        monitor.shouldWatch = { app in
            // Our own window works without the permission; everything else needs it.
            app.processIdentifier == own || (AXIsProcessTrusted() && !AppController.isSkipped(app.bundleIdentifier))
        }
        monitor.onChange = { [weak self] in MainActor.assumeIsolated { self?.reset() } }
        monitor.onPause = { [weak self] field, target in MainActor.assumeIsolated { self?.check(field, target) } }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        lastApp = NSWorkspace.shared.frontmostApplication
        if enabled { resume() }
        setup.modelReady = { [weak self] in
            guard let self, self.enabled else { return }
            self.resume()
        }
        if !CommandLine.arguments.contains("--e2e"), !setup.isComplete { showSetup() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let done = DispatchSemaphore(value: 0)
        let engine = engine
        Task.detached { await engine.stop(); done.signal() }
        _ = done.wait(timeout: .now() + 2)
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
                popup.hide(); hotKeys.disable()
            }
        }
    }

    private func show(_ suggestion: Suggestion) {
        guard let current else { return }
        guard suggestion.fix != nil || suggestion.improved != nil else { popup.hide(); hotKeys.disable(); return }
        FieldMonitor.queue.async { [weak self] in
            let end = max(NSMaxRange(current.target.range) - 1, 0)
            let anchor = current.field.bounds(of: NSRange(location: end, length: 1))
            DispatchQueue.main.async {
                guard let self, self.current?.target == current.target else { return }
                self.popup.show(suggestion, near: anchor ?? NSRect(origin: NSEvent.mouseLocation, size: .zero))
                self.hotKeys.enable()
            }
        }
    }

    private func reset() {
        work?.cancel()
        work = nil
        current = nil
        popup.hide()
        hotKeys.disable()
    }

    func apply(_ kind: CheckKind) {
        guard let current, let suggestion = popup.suggestion,
              let text = kind == .fix ? suggestion.fix : suggestion.improved else { return }
        work?.cancel()
        hotKeys.disable()
        FieldMonitor.queue.async { [weak self, monitor] in
            let ok = current.field.replace(current.target, with: text)
            if ok { monitor.acceptCurrentText(of: current.field) }
            DispatchQueue.main.async {
                guard let self else { return }
                if ok { self.reset(); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let anchor = NSRect(origin: NSEvent.mouseLocation, size: .zero)
                self.popup.show(Suggestion(original: suggestion.original, message: "Couldn't replace the text here. The suggestion is copied, press ⌘V to paste it."), near: anchor)
            }
        }
    }

    private func dismiss() {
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
        func add(_ title: String, _ action: Selector?, on: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        add(enabled ? status : "Off", nil)
        setup.refresh()
        if !setup.isComplete { add("Finish Setup…", #selector(showSetup)) }
        menu.addItem(.separator())
        add("Check Text", #selector(toggleEnabled), on: enabled)
        if let app = lastApp, let id = app.bundleIdentifier {
            add("Check in \(app.localizedName ?? id)", #selector(toggleApp), on: !Self.isSkipped(id))
        }
        add("Launch at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("Try It Out…", #selector(showTryWindow))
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

    @objc private func showSetup() {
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

    func windowWillClose(_ notification: Notification) { setup.unwatch() }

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
