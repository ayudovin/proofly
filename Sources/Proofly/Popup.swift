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
    let id = UUID()
    var message: String
    var button: String
    /// Whether it offers the previous clipboard. Then it goes away once that is back.
    var restores = false
    var action: () -> Void
}

struct SuggestionView: View {
    let suggestion: Suggestion
    var width = PopupLayout.widths[0]
    /// Heights for texts that do not fit. They scroll, while the buttons stay in view.
    var limits: [CheckKind: CGFloat] = [:]
    var apply: (CheckKind) -> Void = { _ in }
    var dismiss: () -> Void = {}
    /// What each button would change, compared once because the popup is laid out several times.
    let texts: [CheckKind: Text]

    init(suggestion: Suggestion, apply: @escaping (CheckKind) -> Void = { _ in }, dismiss: @escaping () -> Void = {}) {
        self.suggestion = suggestion
        self.apply = apply
        self.dismiss = dismiss
        var texts: [CheckKind: Text] = [:]
        if let fix = suggestion.fix { texts[.fix] = Self.diff(suggestion.original, fix) }
        if let improved = suggestion.improved { texts[.improve] = Self.diff(suggestion.original, improved) }
        self.texts = texts
    }

    private static let padding = EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 26)
    var textWidth: CGFloat { width - Self.padding.leading - Self.padding.trailing }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice = suggestion.notice {
                Label(notice.message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(notice.button, action: notice.action).controlSize(.small)
                Text("New suggestions wait until you close this.").font(.caption).foregroundStyle(.secondary)
            }
            if let fix = texts[.fix] {
                section("Fix mistakes", keys: "⌃⌥F", kind: .fix, text: fix)
            }
            if texts.count == 2 { Divider() }
            if let improved = texts[.improve] {
                section("Use better version", keys: "⌃⌥G", kind: .improve, text: improved)
            } else if suggestion.loadingImproved {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Looking for a better version…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(Self.padding)
        .frame(width: width, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(9).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss (⌃⌥⌫)").accessibilityLabel("Dismiss")
        }
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }

    private func section(_ title: String, keys: String, kind: CheckKind, text: Text) -> some View {
        SuggestionSection(text: text, limit: limits[kind]) {
            Button { apply(kind) } label: {
                HStack(spacing: 6) { Text(title); Text(keys).opacity(0.65) }.font(.system(size: 11, weight: .medium))
            }
            .controlSize(.small)
        }
    }

    private static func diff(_ old: String, _ new: String) -> Text {
        var result = AttributedString()
        for part in WordDiff.parts(from: old, to: new) {
            switch part {
            case .same(let s): result += AttributedString(s)
            case .removed(let s):
                var removed = AttributedString(s)
                removed.strikethroughStyle = .single
                removed.foregroundColor = .red
                result += removed + AttributedString("\u{2009}")
            case .added(let s):
                var added = AttributedString(s)
                added.inlinePresentationIntent = .stronglyEmphasized
                added.foregroundColor = .green
                result += added
            }
        }
        return Text(result).font(.system(size: 13))
    }
}

/// A suggested text above its button. The text scrolls if it is taller than `limit`.
private struct SuggestionSection<Accept: View>: View {
    let text: Text
    let limit: CGFloat?
    @ViewBuilder let accept: Accept
    /// Written without `@State`: in the macOS 27 SDK that is a macro, and the Command Line Tools lack its plugin.
    private let bottom = State(initialValue: CGFloat.infinity)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let limit {
                ScrollView {
                    wrapped.padding(.trailing, 12 /* scroll bar */).frame(maxWidth: .infinity, alignment: .leading).background(GeometryReader { content in
                        Color.clear.preference(key: TextBottom.self, value: content.frame(in: .named("scroll")).maxY)
                    })
                }
                .coordinateSpace(name: "scroll")
                .frame(height: limit)
                .onPreferenceChange(TextBottom.self) { bottom.wrappedValue = $0 }
            } else {
                wrapped
            }
            HStack {
                accept
                if let limit, bottom.wrappedValue > limit + 2 {
                    Spacer()
                    // Scroll bars are usually hidden, so say that there is more.
                    Label("Scroll to read the rest", systemImage: "arrow.down").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var wrapped: some View { text.fixedSize(horizontal: false, vertical: true) }
}

private struct TextBottom: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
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
    /// What is on screen: a suggestion or a notice.
    private(set) var suggestion: Suggestion?
    private var queue = PopupQueue<Suggestion, Notice>()
    /// Called with the shortcuts that should work now.
    var shortcutsChanged: (Set<Shortcut>) -> Void = { _ in }
    /// Called when a suggestion no longer has to wait for a notice. Its text may have moved, so it needs a new place.
    var showWaiting: (Suggestion) -> Void = { _ in }
    var apply: (CheckKind) -> Void = { _ in }
    var dismiss: () -> Void = {}
    var isVisible: Bool { panel.isVisible }
    /// Keeps the popup off the screen while a dialog is open, because it would cover the dialog.
    var isPaused = false {
        didSet {
            if isPaused { panel.orderOut(nil) } else if suggestion != nil { panel.orderFrontRegardless() }
            updateShortcuts()
        }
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
        queue.set(suggestion)
        if queue.notice == nil { display(suggestion, near: anchor) }
        updateShortcuts()
    }

    func show(_ notice: Notice) {
        if notice.restores, queue.notices.contains(where: \.restores) { return }
        queue.add(notice, first: notice.restores)
        update()
    }

    func closeNotice() {
        queue.closeNotice()
        update()
    }

    func removeRestoreNotice() {
        queue.removeNotices(where: \.restores)
        update()
    }

    func hideSuggestion() {
        queue.set(nil)
        update()
    }

    /// Hides everything, also notices.
    func hide() {
        queue = PopupQueue()
        update()
    }

    private func update() {
        if let notice = queue.notice {
            if suggestion?.notice?.id != notice.id {  // otherwise leave it where the user has moved it
                display(Suggestion(original: "", notice: notice), near: NSRect(origin: NSEvent.mouseLocation, size: .zero))
            }
        } else if queue.suggestion == nil || suggestion?.notice != nil {
            suggestion = nil
            panel.orderOut(nil)
            if let waiting = queue.suggestion {
                queue.set(nil)
                showWaiting(waiting)
            }
        }
        updateShortcuts()
    }

    private func updateShortcuts() { shortcutsChanged(isPaused ? [] : queue.shortcuts) }

    private func display(_ suggestion: Suggestion, near anchor: NSRect) {
        let screens = NSScreen.screens
        let screen = PopupLayout.screen(for: anchor, in: screens.map(\.frame)).map { screens[$0].visibleFrame }
        show(suggestion, near: anchor, in: (screen ?? anchor).insetBy(dx: 8, dy: 8))
    }

    func show(_ suggestion: Suggestion, near anchor: NSRect, in area: NSRect) {
        let view = layOut(suggestion, maxHeight: PopupLayout.maxHeight(near: anchor, in: area), in: area)
        let size: NSSize
        if isVisible, self.suggestion?.original == suggestion.original, let hosting = panel.contentView as? HostingView {
            hosting.rootView = view  // the better version arrived: keep the place the user has scrolled to
            size = hosting.fittingSize
        } else {
            let hosting = HostingView(rootView: view)
            size = hosting.fittingSize
            panel.contentView = hosting
        }
        self.suggestion = suggestion
        panel.isMovableByWindowBackground = suggestion.notice != nil
        panel.setFrame(PopupLayout.frame(size: size, near: anchor, in: area), display: true)
        panel.invalidateShadow()
        if !isPaused { panel.orderFrontRegardless() }
    }

    /// Picks a width, and lets the texts scroll if the whole suggestion is still taller than `maxHeight`.
    private func layOut(_ suggestion: Suggestion, maxHeight: CGFloat, in area: NSRect) -> SuggestionView {
        func height(_ view: some View) -> CGFloat { NSHostingView(rootView: view).fittingSize.height }
        var view = SuggestionView(suggestion: suggestion, apply: apply, dismiss: dismiss)
        var total: CGFloat = 0
        view.width = PopupLayout.width(maxHeight: maxHeight, in: area) { width in
            view.width = width
            total = height(view)
            return total
        }
        guard total > maxHeight else { return view }
        let kinds = Array(view.texts.keys)
        let needs = kinds.map { height(view.texts[$0]!.fixedSize(horizontal: false, vertical: true).frame(width: view.textWidth)) }
        let room = maxHeight - (total - needs.reduce(0, +))
        for (index, given) in PopupLayout.share(room, between: needs).enumerated() where given < needs[index] {
            view.limits[kinds[index]] = given.rounded(.down)
        }
        return view
    }

    func snapshot() -> Data? {
        guard let view = panel.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image.representation(using: .png, properties: [:])
    }
}
