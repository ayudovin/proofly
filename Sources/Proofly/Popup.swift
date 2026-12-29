import AppKit
import SwiftUI
import ProoflyCore

struct Suggestion {
    var original: String
    var fix: String?
    var improved: String?
    var loadingImproved = false
    var notice: Notice?
}

/// Shown instead of suggestions when a replacement needs the user's decision.
struct Notice {
    var message: String
    var button: String
    /// Whether it offers the previous clipboard. Then it goes away once that is back.
    var restores = false
    var action: () -> Void
}

struct SuggestionView: View {
    let suggestion: Suggestion
    var apply: (CheckKind) -> Void = { _ in }
    var dismiss: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = suggestion.notice {
                Label(notice.message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(notice.button, action: notice.action).controlSize(.small)
            }
            if let fix = suggestion.fix {
                section("Fix mistakes", keys: "⌃⌥F", kind: .fix, text: diff(suggestion.original, fix))
            }
            if suggestion.fix != nil, suggestion.improved != nil { Divider() }
            if let improved = suggestion.improved {
                section("Use better version", keys: "⌃⌥G", kind: .improve, text: Text(improved))
            } else if suggestion.loadingImproved {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Looking for a better version…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .padding(.trailing, 14)
        .frame(width: 380, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(9).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss (⌃⌥⌫)").accessibilityLabel("Dismiss")
        }
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private func section(_ title: String, keys: String, kind: CheckKind, text: Text) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            text.font(.system(size: 13)).lineLimit(9).fixedSize(horizontal: false, vertical: true)
            Button { apply(kind) } label: {
                HStack(spacing: 6) { Text(title); Text(keys).opacity(0.65) }.font(.system(size: 11, weight: .medium))
            }
            .controlSize(.small)
        }
    }

    private func diff(_ old: String, _ new: String) -> Text {
        WordDiff.parts(from: old, to: new).reduce(Text("")) { result, part in
            switch part {
            case .same(let s): return result + Text(s)
            case .removed(let s): return result + Text(s).strikethrough().foregroundColor(.red) + Text("\u{2009}")
            case .added(let s): return result + Text(s).foregroundColor(.green).bold()
            }
        }
    }
}

/// A floating panel that never takes the keyboard focus from the app being typed in.
final class Popup {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private final class HostingView: NSHostingView<SuggestionView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let panel: Panel
    private(set) var suggestion: Suggestion?
    var apply: (CheckKind) -> Void = { _ in }
    var dismiss: () -> Void = {}
    var isVisible: Bool { panel.isVisible }
    /// Keeps the popup off the screen while a dialog is open, because it would cover the dialog.
    var isPaused = false {
        didSet { if isPaused { panel.orderOut(nil) } else if suggestion != nil { panel.orderFrontRegardless() } }
    }

    init() {
        panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    func show(_ suggestion: Suggestion, near anchor: NSRect) {
        self.suggestion = suggestion
        let view = HostingView(rootView: SuggestionView(suggestion: suggestion, apply: apply, dismiss: dismiss))
        let size = view.fittingSize
        panel.contentView = view

        let screen = NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main
        let area = (screen?.visibleFrame ?? anchor).insetBy(dx: 8, dy: 8)
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - 8)
        if origin.y < area.minY { origin.y = anchor.maxY + 8 }
        origin.x = min(max(origin.x, area.minX), area.maxX - size.width)
        origin.y = min(max(origin.y, area.minY), area.maxY - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.invalidateShadow()
        if !isPaused { panel.orderFrontRegardless() }
    }

    func snapshot() -> Data? {
        guard let view = panel.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }

    func hide() {
        suggestion = nil
        panel.orderOut(nil)
    }
}
