import AppKit
import SwiftUI
import ProoflyCore

/// What still has to happen before Proofly can work: download the model, allow access to text.
@MainActor
final class SetupState: ObservableObject {
    enum Model: Equatable { case missing, downloading(Int64), verifying, ready, failed(String) }

    @Published var model: Model
    @Published var status: AccessStatus
    @Published var askedForAccess = false
    /// The room on the screen. With less than the text needs, the steps scroll.
    @Published var maxHeight = CGFloat.infinity
    var modelReady: () -> Void = {}
    /// The app whose menu item opened the window.
    var wanted: AccessStatus.App?
    /// Open apps in which Proofly is on, the most recent one first.
    var openApps: () -> [AccessStatus.App] = { [] }

    private var download: Task<Void, Never>?
    private var timer: Timer?
    let file = ModelFile.standard
    let page: PermissionPage
    private let permission: TextPermission

    init(model: Model? = nil, status: AccessStatus? = nil, page: PermissionPage = .current, permission: TextPermission = .system) {
        self.model = model ?? (Engine.hasModel ? .ready : .missing)
        self.status = status ?? AccessStatus(permission.access(), wanted: nil, open: [], isChosen: permission.isChosen)
        self.page = page
        self.permission = permission
    }

    /// Whether the user did both steps. Proofly may still not know an app that works, which is no reason to open the window at every launch.
    var isComplete: Bool { model == .ready && permission.access() != .denied }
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
        NeededHeight(max: state.maxHeight) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(heading.title).font(.title2.bold())
                        Text(heading.subtitle)
                            .foregroundStyle(.secondary)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        step(1, "Download the language model", done: state.model == .ready) { modelDetails }
                        step(2, "Allow access to text in other apps", done: state.status.isReady) { accessDetails }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                HStack {
                    Spacer()
                    Button("Try It Out", action: tryIt).disabled(state.model != .ready)
                    Button(state.isReady ? "Done" : "Later", action: close).keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 480)
        }
    }

    /// Without the model, both steps are still the news.
    private var heading: AccessStatus { state.model == .ready ? state.status : .denied }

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

/// Takes the height that all the text needs, up to `max`. Otherwise the window gets the smallest height that SwiftUI accepts, which cuts text.
private struct NeededHeight: Layout {
    let max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let needed = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: needed.width, height: min(needed.height, max))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Grows and shrinks with its text, and stays on the screen.
class SetupWindow: NSWindow {
    private let state: SetupState
    /// The part of the screen without the menu bar and the Dock.
    var area: NSRect? { (screen ?? .main)?.visibleFrame }

    init(_ state: SetupState, tryIt: @escaping () -> Void, close: @escaping () -> Void) {
        self.state = state
        super.init(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        contentViewController = NSHostingController(rootView: SetupView(state: state, tryIt: tryIt, close: close))
        title = "Proofly Setup"
        isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(self, selector: #selector(useRoom), name: NSWindow.didChangeScreenNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(stayOnScreen), name: NSWindow.didResizeNotification, object: self)
        useRoom()
        if let size = contentView?.fittingSize { setContentSize(size) }  // otherwise it is centered while it is still empty
        center()
    }

    @objc private func useRoom() {
        guard let area else { return }
        let room = contentRect(forFrameRect: area).height
        if state.maxHeight != room { state.maxHeight = room }
    }

    /// The window grows downwards, which could hide its buttons.
    @objc private func stayOnScreen() {
        guard let area else { return }
        let bottom = max(area.minY, min(frame.minY, area.maxY - frame.height))
        if frame.minY != bottom { setFrameOrigin(NSPoint(x: frame.minX, y: bottom)) }
    }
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
