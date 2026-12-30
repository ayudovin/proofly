import AppKit
import ProoflyCore

/// Not part of Proofly. `update-test.sh` adds this file to its own copy of the code, so that it can use the copy's menu and Sparkle's
/// windows without a person and without the Accessibility permission. It reads `command` in the test folder and writes `app.log`.
@MainActor
enum TestDriver {
    private static let folder = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "testFolder")!)
    private static let version = Bundle.main.infoDictionary!["CFBundleShortVersionString"] as! String
    private static var last = (try? String(contentsOf: folder.appending(path: "command"), encoding: .utf8)) ?? ""

    static func start(_ controller: AppController) {
        // Started from a terminal with the permission, a test copy would have it too.
        if AXIsProcessTrusted() { log("STOP this copy has the Accessibility permission"); exit(3) }
        _ = last  // a command from before this start is not for this copy, and Swift reads the file only at the first use
        log("start pid=\(ProcessInfo.processInfo.processIdentifier) old-servers=[\(servers())]")
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { log("took-focus") }
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { poll(controller) } }
        RunLoop.main.add(timer, forMode: .common)  // also while an alert is open
    }

    private static func log(_ text: String) {
        let line = "\(String(format: "%.2f", Date().timeIntervalSince1970)) \(version) \(text.replacingOccurrences(of: "\n", with: " "))\n"
        let file = folder.appending(path: "app.log")
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let handle = try! FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        try? handle.close()
    }

    /// The model servers of this copy, also ones left over from the version before.
    private static func servers() -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        // macOS shows the same folder as /var/... or /private/var/..., depending on who started the program.
        let app = Bundle.main.bundlePath, path = app.hasPrefix("/private/") ? String(app.dropFirst("/private".count)) : app
        process.arguments = ["-f", "^(/private)?" + path + "/Contents/Helpers/llama-server"]
        process.standardOutput = pipe
        try! process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: output, as: UTF8.self).split(separator: "\n").joined(separator: " ")
    }

    private static func poll(_ controller: AppController) {
        guard let text = try? String(contentsOf: folder.appending(path: "command"), encoding: .utf8), text != last, text.hasSuffix("\n") else { return }
        last = text
        let words = text.dropLast().split(separator: " ", maxSplits: 2).map(String.init)  // number, command, argument
        let number = words[0], argument = words.count > 2 ? words[2] : ""
        func reply(_ text: String) { log("reply \(number) \(text)") }

        let menu = NSMenu()
        menu.autoenablesItems = false
        controller.menuNeedsUpdate(menu)
        switch words[1] {
        case "menu":
            reply(menu.items.filter { !$0.isSeparatorItem }.map { "[\($0.action == nil ? "-" : $0.state == .on ? "x" : " ")] \($0.title)" }.joined(separator: " | "))
        case "choose":
            guard let item = menu.items.first(where: { $0.title.hasPrefix(argument) }), let action = item.action else { return reply("FAIL no such item") }
            reply("ok")
            NSApp.sendAction(action, to: item.target, from: item)
        case "windows":
            reply(windows().map { window in ([window.title] + texts(window.contentView)).filter { !$0.isEmpty }.joined(separator: " / ") }.joined(separator: " || "))
        case "press":
            let buttons = windows().flatMap { all(NSButton.self, in: $0.contentView) }
            guard let button = buttons.first(where: { $0.title == argument && $0.isEnabled && !$0.isHiddenOrHasHiddenAncestor }) else { return reply("FAIL no such button") }
            reply("ok")
            button.performClick(nil)
        case "close": windows().forEach { $0.performClose(nil) }; reply("ok")
        case "download": controller.setup.startDownload(); reply("ok")
        case "pause": controller.setup.pauseDownload(); reply("ok")
        case "model": reply("\(controller.setup.model)")
        case "correct":
            Task {
                do { reply("answer: \(try await controller.engine.check(argument, kind: .fix, language: .english) ?? "-") servers=[\(servers())]") }
                catch { reply("FAIL \(error.localizedDescription)") }
            }
        case "quit": reply("ok"); NSApp.terminate(nil)
        default: reply("FAIL unknown command")
        }
    }

    /// Without the menu bar icon, which is a window too.
    private static func windows() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) } }

    private static func all<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        return ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { all(type, in: $0) }
    }

    private static func texts(_ view: NSView?) -> [String] {
        all(NSControl.self, in: view).filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { ($0 as? NSButton)?.title ?? ($0 as? NSTextField)?.stringValue }
    }
}
