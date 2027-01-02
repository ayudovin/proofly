import Foundation

/// The list in System Settings → Privacy & Security that lets Proofly read and replace text in other apps.
/// macOS 27 renamed it, and 27.3 split it.
public enum PermissionPage: CaseIterable, Sendable {
    /// Up to macOS 26.
    case accessibility
    /// macOS 27.0 to 27.2.
    case deviceControl
    /// macOS 27.3 and later. "Accessibility" is a separate list there, only for assistive apps such as screen readers.
    case protectionOverride

    public init(major: Int, minor: Int) {
        if (major, minor) >= (27, 3) { self = .protectionOverride } else { self = major == 27 ? .deviceControl : .accessibility }
    }

    public static var current: PermissionPage {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return PermissionPage(major: version.majorVersion, minor: version.minorVersion)
    }

    public var name: String {
        switch self {
        case .accessibility: "Accessibility"
        case .deviceControl: "Device Control and Data Access"
        case .protectionOverride: "System & App Protection Override"
        }
    }

    /// Opens the list on every version. Apple does not document it; on 27.3 this was tried on 27.3.1.
    public static let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// What to do in System Settings, in order. The labels are those of macOS 27.3.1, which differ from Apple's support article.
    public var steps: [String] {
        guard self == .protectionOverride else { return ["Turn on Proofly in Privacy & Security → \(name)."] }
        return [
            "Go to Privacy & Security → \(name). The button below opens it.",
            "Click + under the list and select Proofly. If + shows a menu, look under Recently Requested first. Choose App… opens the file picker.",
            "Click Choose Apps and add the apps you write in. Set each one to Always; macOS adds it as Ask First.",
        ]
    }

    /// What else the user can choose, and what it means. Nil if there is only a switch.
    public var alternative: String? {
        guard self == .protectionOverride else { return nil }
        return "Choose Apps is the normal way. Override System Protections makes Proofly work in every app, but macOS then warns that it can't "
            + "protect your data from Proofly. You have to confirm five points, from reading all your data to monitoring everything you type. "
            + "Proofly uses this only to read and replace the text you are typing."
    }
}

/// How far the user lets Proofly read and replace text in other apps.
public enum TextAccess: Equatable, Sendable {
    case denied
    /// macOS 27.3 and later: only the apps the user chose.
    case chosenApps
    case allApps

    /// `trusted` is true as soon as one app is allowed. `allApps` is nil on versions that cannot limit access to some apps.
    public init(trusted: Bool, allApps: Bool?) {
        self = !trusted ? .denied : allApps == false ? .chosenApps : .allApps
    }

    /// `isChosen` asks macOS about one app, only when the answer depends on it.
    public func covers(_ bundleID: String?, isChosen: (String) -> Bool) -> Bool {
        switch self {
        case .denied: false
        case .allApps: true
        case .chosenApps: bundleID.map(isChosen) ?? false
        }
    }
}

/// What the setup window can say about access. macOS does not list the chosen apps and gives the same answer for an app on Ask First
/// as for one that was not chosen, so Proofly knows only about apps it can ask for by name.
public enum AccessStatus: Equatable, Sendable {
    public struct App: Equatable, Sendable {
        public let id, name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    case denied
    case allApps
    /// Some apps were chosen, and this one is known to be allowed.
    case works(in: String)
    /// The user wants to allow this app, and it is not allowed yet.
    case notYet(in: String)
    /// Some apps were chosen, but none that is open now is known to be allowed.
    case unknown

    /// `wanted` is the app whose menu item opened the window. `open` holds the open apps in which Proofly is on.
    public init(_ access: TextAccess, wanted: App?, open: [App], isChosen: (String) -> Bool) {
        switch access {
        case .denied: self = .denied
        case .allApps: self = .allApps
        case .chosenApps:
            if let wanted { self = isChosen(wanted.id) ? .works(in: wanted.name) : .notYet(in: wanted.name); return }
            self = open.first { isChosen($0.id) }.map { .works(in: $0.name) } ?? .unknown
        }
    }

    /// Whether Proofly knows that it works in at least one app.
    public var isReady: Bool {
        switch self {
        case .allApps, .works: true
        case .denied, .notYet, .unknown: false
        }
    }

    public var title: String {
        switch self {
        case .allApps, .works: "Proofly is ready"
        case .notYet(let app): "Allow Proofly in \(app)"
        case .unknown: "Check the apps you chose"
        case .denied: "Set up Proofly"
        }
    }

    public var subtitle: String {
        switch self {
        case .allApps: "Type in English in any app and pause for a second."
        case .works(let app): "Type in English in \(app) and pause for a second."
        case .notYet(let app): "Proofly gives no suggestions in \(app) yet."
        case .unknown: "Proofly doesn't know yet whether it works in any app."
        case .denied: "Two steps, and your text never leaves this Mac."
        }
    }

    /// What to say about access. Empty without access, where the steps are shown.
    public var details: [String] {
        let row = "click ⓘ next to Proofly in Privacy & Security → \(PermissionPage.protectionOverride.name)"
        switch self {
        case .denied: return []
        case .allApps: return ["Allowed."]
        case .works(let app):
            return ["Allowed in \(app). Proofly also works in other apps you added, if they are set to Always. Everywhere else it stays quiet.",
                    "To add an app, \(row). Then set the app to Always; macOS adds it as Ask First."]
        case .notYet(let app):
            return ["\(app) is not allowed yet, or it is set to Ask First. It must be set to Always.",
                    "To change this, \(row). Add \(app) if it is missing, and set it to Always; macOS adds it as Ask First."]
        case .unknown:
            return ["You chose some apps, but Proofly is not allowed in any app that is open now. With Ask First, it stays quiet.",
                    "Open an app you chose. If nothing changes here, \(row) and set the app to Always."]
        }
    }
}
