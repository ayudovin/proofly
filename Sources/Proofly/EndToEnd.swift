import AppKit
import ProoflyCore

/// `Proofly --e2e [popup.png]`: types into the app's own window, waits for the popup and applies the fix.
/// Downloads the model first if it is missing. Add `-modelFolder <folder>` to test that without touching the real one.
@MainActor
enum EndToEnd {
    static func run(_ controller: AppController, screenshot: String?) {
        Task {
            func finish(_ message: String, _ code: Int32) -> Never {
                print(message)
                exit(code)  // the server's shell wrapper stops it once we are gone
            }
            func wait(_ seconds: Double, until condition: () -> Bool) async -> Bool {
                let end = Date().addingTimeInterval(seconds)
                while Date() < end {
                    if condition() { return true }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return condition()
            }
            if !Engine.hasModel {
                print("downloading the model, \(controller.setup.file.partialSize(in: Engine.modelFolder)) bytes already there")
                controller.setup.startDownload()
                _ = await wait(1800, until: {
                    if case .failed = controller.setup.model { return true }
                    return controller.setup.model == .ready
                })
                guard controller.setup.model == .ready else { finish("FAIL: \(controller.setup.model)", 1) }
                print("model ready")
            }
            do { try await controller.engine.start() } catch { finish("FAIL: \(error.localizedDescription)", 1) }
            controller.showTryWindow()
            let view = controller.tryText!
            view.string = "Keep this line.\n\n"
            try? await Task.sleep(for: .seconds(1))
            guard NSApp.isActive else { finish("SKIP: the window could not become active", 2) }

            let typed = "I am working in this company since 5 years and I has many experiense."
            view.insertText(typed, replacementRange: NSRange(location: view.string.utf16.count, length: 0))
            let started = Date()
            guard await wait(15, until: { controller.popup.suggestion?.fix != nil }) else { finish("FAIL: no fix suggested", 1) }
            print(String(format: "popup after %.2fs", Date().timeIntervalSince(started)))
            guard await wait(15, until: { controller.popup.suggestion?.loadingImproved == false }) else { finish("FAIL: no final state", 1) }
            let suggestion = controller.popup.suggestion!
            print("fix:    ", suggestion.fix ?? "-", "\nimprove:", suggestion.improved ?? "-")
            if let screenshot {
                try? await Task.sleep(for: .milliseconds(300))
                try? controller.popup.snapshot()?.write(to: URL(fileURLWithPath: screenshot))
            }
            controller.apply(.fix)
            let expected = "Keep this line.\n\n" + suggestion.fix!
            guard await wait(5, until: { view.string == expected && !controller.popup.isVisible }) else { finish("FAIL: text is \(view.string)", 1) }
            try? await Task.sleep(for: .seconds(2))
            guard !controller.popup.isVisible else { finish("FAIL: popup came back after applying", 1) }

            view.insertText("\nПривет, это текст на русском языке", replacementRange: NSRange(location: view.string.utf16.count, length: 0))
            try? await Task.sleep(for: .seconds(3))
            guard !controller.popup.isVisible else { finish("FAIL: popup on Russian text", 1) }
            finish("PASS", 0)
        }
    }
}
