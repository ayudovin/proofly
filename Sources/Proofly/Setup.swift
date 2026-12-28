import AppKit
import SwiftUI
import ProoflyCore

/// What still has to happen before Proofly can work: download the model, allow access to text.
@MainActor
final class SetupState: ObservableObject {
    enum Model: Equatable { case missing, downloading(Int64), verifying, ready, failed(String) }

    @Published var model: Model
    @Published var trusted: Bool
    @Published var askedForAccess = false
    var modelReady: () -> Void = {}

    private var download: Task<Void, Never>?
    private var timer: Timer?
    let file = ModelFile.standard

    init(model: Model? = nil, trusted: Bool? = nil) {
        self.model = model ?? (Engine.hasModel ? .ready : .missing)
        self.trusted = trusted ?? AXIsProcessTrusted()
    }

    var isComplete: Bool { model == .ready && trusted }

    /// macOS sends no notification when the user flips the switch, so check while the window is open.
    func watch() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    func unwatch() { timer?.invalidate(); timer = nil }

    func refresh() {
        let now = AXIsProcessTrusted()
        if now != trusted { trusted = now }
    }

    func startDownload() {
        guard download == nil else { return }
        model = .downloading(file.partialSize(in: Engine.modelFolder))
        download = Task {
            do {
                try await ModelDownloader.download(file, to: Engine.modelFolder) { progress in
                    Task { @MainActor in self.show(progress) }
                }
                download = nil
                model = .ready
                modelReady()
            } catch {
                download = nil
                model = error is CancellationError ? .missing : .failed(error.localizedDescription)
            }
        }
    }

    func pauseDownload() { download?.cancel() }

    private func show(_ progress: DownloadProgress) {
        guard download != nil else { return }  // a late update after the end
        switch progress {
        case .downloading(let bytes): if model != .verifying { model = .downloading(bytes) }
        case .verifying: model = .verifying
        }
    }

    func allowAccess() {
        // Adds Proofly to the list, then opens the right page.
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        askedForAccess = true
    }
}

struct SetupView: View {
    @ObservedObject var state: SetupState
    var tryIt: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.isComplete ? "Proofly is ready" : "Set up Proofly").font(.title2.bold())
                    Text(state.isComplete ? "Type in English in any app and pause for a second." : "Two steps, and your text never leaves this Mac.")
                        .foregroundStyle(.secondary)
                }
            }
            step(1, "Download the language model", done: state.model == .ready) { modelDetails }
            step(2, "Allow access to text in other apps", done: state.trusted) { accessDetails }
            HStack {
                Spacer()
                Button("Try It Out", action: tryIt).disabled(state.model != .ready)
                Button(state.isComplete ? "Done" : "Later", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    @ViewBuilder private var modelDetails: some View {
        let total = size(state.file.size)
        switch state.model {
        case .ready:
            note("Installed.")
        case .missing:
            let saved = state.file.partialSize(in: Engine.modelFolder)
            note("It finds mistakes right on your Mac. The download is \(total).")
            Button(saved > 0 ? "Continue Download" : "Download") { state.startDownload() }
        case .downloading(let bytes):
            ProgressView(value: Double(bytes), total: Double(state.file.size)).accessibilityLabel("Model download")
            HStack {
                note("\(size(bytes)) of \(total)").monospacedDigit()
                Spacer()
                Button("Pause") { state.pauseDownload() }.controlSize(.small)
            }
        case .verifying:
            HStack(spacing: 8) { ProgressView().controlSize(.small); note("Checking the file…") }
        case .failed(let message):
            Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { state.startDownload() }
        }
    }

    @ViewBuilder private var accessDetails: some View {
        if state.trusted {
            note("Allowed.")
        } else {
            note("Proofly reads the paragraph you are typing and replaces it when you accept a suggestion. Turn on Proofly in System Settings.")
            Button("Open System Settings") { state.allowAccess() }
            if state.askedForAccess {
                note("Already on, but this step isn't done? Remove Proofly from the list with “−”, then click the button again.").font(.caption)
            }
        }
    }

    private func step(_ number: Int, _ title: String, done: Bool, @ViewBuilder details: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2).foregroundStyle(done ? Color.green : Color.secondary).accessibilityLabel(done ? "Done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                details()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func note(_ text: String) -> Text { Text(text).foregroundColor(.secondary) }
    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
}

/// `Proofly --setup-snapshots <folder>`: saves pictures of the setup window in each state.
@MainActor
enum SetupSnapshots {
    static func run(to folder: String) {
        let half = ModelFile.standard.size / 2
        let states: [(String, SetupState)] = [
            ("1-start", SetupState(model: .missing, trusted: false)),
            ("2-downloading", SetupState(model: .downloading(half), trusted: false)),
            ("3-failed", SetupState(model: .failed(DownloadError.incomplete.localizedDescription), trusted: true)),
            ("4-ready", SetupState(model: .ready, trusted: true)),
        ]
        states[1].1.askedForAccess = true
        for (name, state) in states {
            let view = NSHostingView(rootView: SetupView(state: state).background(Color(nsColor: .windowBackgroundColor)))
            view.frame.size = view.fittingSize
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: name + ".png"))
        }
        exit(0)
    }
}
