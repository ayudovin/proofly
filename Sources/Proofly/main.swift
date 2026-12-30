import AppKit
import SwiftUI
import ProoflyCore

_ = Engine.signature  // now, while the app on disk is still the one that runs
let arguments = Array(CommandLine.arguments.dropFirst())
// Before anything reads the settings. There is no bundle ID in `swift run`.
if let id = Bundle.main.bundleIdentifier { OldSettings.copyOnce(to: .standard, domain: id) }
if arguments.first == "--check" {
    let engine = Engine()
    Task {
        // Two texts at a time: the server has two slots.
        let texts = Array(arguments.dropFirst())
        try? await engine.start()
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<2 {
                group.addTask {
                    for index in stride(from: worker, to: texts.count, by: 2) {
                        var report = "in       \(texts[index])\n"
                        for kind in [CheckKind.fix, .improve] {
                            let started = Date()
                            let result: String
                            do { result = try await engine.check(texts[index], kind: kind, language: .english) ?? "<rejected>" }
                            catch { result = "error: \(error.localizedDescription)" }
                            let seconds = String(format: "%.2fs", Date().timeIntervalSince(started))
                            report += "\(kind == .fix ? "fix    " : "improve") \(seconds)  \(result)\n"
                        }
                        print(report)
                    }
                }
            }
        }
        await engine.stop()
        exit(0)
    }
    dispatchMain()
}

if arguments.first == "--permission-check" { MainActor.assumeIsolated { PermissionCheck.run() } }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let pasteCheck = arguments.first == "--paste-check"
    let controller = AppController(clipboard: pasteCheck ? ClipboardLoan(PasteCheck.board) : ClipboardLoan())
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    if arguments.first == "--setup-snapshots", arguments.count > 1 { SetupSnapshots.run(to: arguments[1]) }
    if arguments.first == "--e2e" { EndToEnd.run(controller, screenshot: arguments.dropFirst().first) }
    if pasteCheck { PasteCheck.run(controller, screenshot: arguments.dropFirst().first) }
    withExtendedLifetime(controller) { app.run() }
}
