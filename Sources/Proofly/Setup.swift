import AppKit
import SwiftUI
import ProoflyCore

/// What still has to happen before Proofly can work: download the model, allow access to text.
/// A model from an earlier version keeps working, so a newer one is only an offer.
@MainActor
final class SetupState: ObservableObject {
    /// The current standard model. `downloaded`, `starting` and `notStarted` are only for a change from an earlier one.
    enum Model: Equatable { case missing, downloading(Int64), verifying, downloaded, starting, notStarted, ready, failed(String) }

    @Published var model: Model
    @Published private(set) var usesEarlier: Bool
    @Published var status: AccessStatus
    @Published var askedForAccess = false
    var modelReady: () -> Void = {}
    /// Changes the running model. Throws `CancellationError` if that has to wait.
    var changeModel: (ModelStore) async throws -> Void = { _ in throw CancellationError() }
    /// The app whose menu item opened the window.
    var wanted: AccessStatus.App?
    /// Open apps in which Proofly is on, the most recent one first.
    var openApps: () -> [AccessStatus.App] = { [] }

    private var download: Task<Void, Never>?
    private var timer: Timer?
    let file = ModelFile.standard
    let page: PermissionPage
    private let permission: TextPermission

    init(model: Model? = nil, usesEarlier: Bool? = nil, status: AccessStatus? = nil, page: PermissionPage = .current, permission: TextPermission = .system) {
        let store = Engine.store
        self.model = model ?? Self.model(in: store)
        self.usesEarlier = usesEarlier ?? store.usesEarlier
        self.status = status ?? AccessStatus(permission.access(), wanted: nil, open: [], isChosen: permission.isChosen)
        self.page = page
        self.permission = permission
    }

    /// Whether the user did both steps. Proofly may still not know an app that works, which is no reason to open the window at every launch.
    var isComplete: Bool { hasModel && permission.access() != .denied }
    var hasModel: Bool { model == .ready || usesEarlier }
    var isReady: Bool { model == .ready && status.isReady }

    /// macOS sends no notification when the user allows access, so check while the window is open.
    func watch() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    func unwatch() { timer?.invalidate(); timer = nil }

    func refresh() {
        let now = AccessStatus(permission.access(), wanted: wanted, open: openApps(), isChosen: permission.isChosen)
        if now != status { status = now }
    }

    private static func model(in store: ModelStore) -> Model {
        if store.hasFailed { return .notStarted }
        if store.isDownloaded { return .downloaded }
        return store.usesEarlier || !store.hasModel ? .missing : .ready
    }

    /// The menu item for a newer model.
    var offer: String? {
        guard usesEarlier else { return nil }
        return model == .missing ? "Better Model Available (\(file.size.formatted(.byteCount(style: .file))))…" : "Model Change…"
    }

    func startDownload() {
        guard download == nil else { return }
        if !Engine.store.isDownloaded { model = .downloading(file.partialSize(in: Engine.modelFolder)) }
        update(mayDownload: true)
    }

    /// Finishes a change that was interrupted after the download.
    func continueChange() {
        let store = Engine.store
        guard download == nil, store.isDownloaded, !store.hasFailed else { return }
        update(mayDownload: false)
    }

    private func update(mayDownload: Bool) {
        let store = Engine.store
        download = Task {
            var result: Model?
            do {
                let isInUse = try await store.update(mayDownload: mayDownload) { progress in
                    Task { @MainActor in self.show(progress) }
                } change: { store in
                    model = .starting
                    try await changeModel(store)
                }
                result = isInUse ? .ready : .missing
            } catch is CancellationError {
            } catch ModelChangeError.newModelFailed {
                result = .notStarted
            } catch {
                result = .failed(error.localizedDescription)
            }
            download = nil
            usesEarlier = store.usesEarlier
            model = result ?? Self.model(in: store)
            if model == .ready { modelReady() }
        }
    }

    func pauseDownload() { download?.cancel() }

    private func show(_ progress: DownloadProgress) {
        guard download != nil, model != .starting else { return }  // a late update after the end
        switch progress {
        case .downloading(let bytes): if model != .verifying { model = .downloading(bytes) }
        case .verifying: model = .verifying
        }
    }

    func allowAccess() {
        // Adds Proofly to the list, then opens the list.
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(PermissionPage.url)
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
                    Text(heading.title).font(.title2.bold())
                    Text(heading.subtitle)
                        .foregroundStyle(.secondary)
                }
            }
            step(1, state.usesEarlier ? "Change to a better language model" : "Download the language model", done: state.hasModel) { modelDetails }
            step(2, "Allow access to text in other apps", done: state.status.isReady) { accessDetails }
            HStack {
                Spacer()
                Button("Try It Out", action: tryIt).disabled(!state.hasModel)
                Button(state.isReady ? "Done" : "Later", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    /// Without the model, both steps are still the news.
    private var heading: AccessStatus { state.hasModel ? state.status : .denied }

    @ViewBuilder private var modelDetails: some View {
        let total = size(state.file.size)
        switch state.model {
        case .ready:
            note("Installed.")
        case .missing:
            let saved = state.file.partialSize(in: Engine.modelFolder)
            if state.usesEarlier {
                note("A better model is available. The download is \(total). Proofly keeps working with the current model until the new one works, and then deletes the current one.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                note("It finds mistakes right on your Mac. The download is \(total).")
            }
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
        case .downloaded:
            note("The new model is downloaded. Proofly changes to it when Check Text is on.").fixedSize(horizontal: false, vertical: true)
        case .starting:
            HStack(spacing: 8) { ProgressView().controlSize(.small); note("Starting the new model…") }
        case .notStarted:
            Text("The new model did not start. Proofly keeps using the current one.").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { state.startDownload() }
        case .failed(let message):
            Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            if state.usesEarlier { note("Proofly keeps using the current model.") }
            Button("Try Again") { state.startDownload() }
        }
    }

    @ViewBuilder private var accessDetails: some View {
        let details = state.status.details
        ForEach(details, id: \.self) { note($0).fixedSize(horizontal: false, vertical: true) }
        if details.count > 1 { Button("Open System Settings") { NSWorkspace.shared.open(PermissionPage.url) } }
        if state.status == .denied {
            let steps = state.page.steps
            if steps.count == 1 {
                note("Proofly reads the paragraph you are typing and replaces it when you accept a suggestion. \(steps[0])")
            } else {
                note("Proofly reads the paragraph you are typing and replaces it when you accept a suggestion. In System Settings:")
                ForEach(steps.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        note("\(index + 1).").monospacedDigit()
                        note(steps[index]).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let alternative = state.page.alternative { note(alternative).font(.caption).fixedSize(horizontal: false, vertical: true) }
            Button("Open System Settings") { state.allowAccess() }
            if state.askedForAccess {
                note(steps.count == 1 ? "Already on, but this step isn't done? Remove Proofly from the list with “−”, then click the button again."
                    : "Already in the list, but this step isn't done? Remove Proofly with “−”, then add it again.").font(.caption)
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

/// `Proofly --setup-snapshots <folder>`: saves pictures of the setup window in each state and for each macOS version.
@MainActor
enum SetupSnapshots {
    static func run(to folder: String) {
        let half = ModelFile.standard.size / 2
        let states: [(String, SetupState)] = [
            ("1-start", SetupState(model: .missing, status: .denied, page: .deviceControl)),
            ("2-downloading", SetupState(model: .downloading(half), status: .denied, page: .deviceControl)),
            ("3-failed", SetupState(model: .failed(DownloadError.incomplete.localizedDescription), status: .allApps)),
            ("4-ready", SetupState(model: .ready, status: .allApps)),
            ("5-macos-26", SetupState(model: .missing, status: .denied, page: .accessibility)),
            ("6-macos-27.3", SetupState(model: .ready, status: .denied, page: .protectionOverride)),
            ("7-macos-27.3-asked", SetupState(model: .ready, status: .denied, page: .protectionOverride)),
            ("8-macos-27.3-works", SetupState(model: .ready, status: .works(in: "Notes"), page: .protectionOverride)),
            ("9-macos-27.3-not-yet", SetupState(model: .ready, status: .notYet(in: "TextEdit"), page: .protectionOverride)),
            ("10-macos-27.3-unknown", SetupState(model: .ready, status: .unknown, page: .protectionOverride)),
            ("11-better-model", SetupState(model: .missing, usesEarlier: true, status: .allApps)),
            ("12-better-model-failed", SetupState(model: .failed(DownloadError.wrongChecksum.localizedDescription), usesEarlier: true, status: .allApps)),
            ("13-better-model-starting", SetupState(model: .starting, usesEarlier: true, status: .allApps)),
            ("14-better-model-not-started", SetupState(model: .notStarted, usesEarlier: true, status: .allApps)),
        ]
        for index in [1, 6] { states[index].1.askedForAccess = true }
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
