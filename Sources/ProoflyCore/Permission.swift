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

    /// Apple documents no address for the 27.3 list, so that version opens Privacy & Security, and the steps name the list.
    public var url: URL {
        let privacy = "x-apple.systempreferences:com.apple.preference.security"
        return URL(string: self == .protectionOverride ? privacy : privacy + "?Privacy_Accessibility")!
    }

    /// What to do in System Settings, in order. The labels are those of macOS 27.3.1, which differ from Apple's support article.
    public var steps: [String] {
        guard self == .protectionOverride else { return ["Turn on Proofly in Privacy & Security → \(name)."] }
        return [
            "In Privacy & Security, open \(name). The Accessibility list there is only for apps such as screen readers.",
            "Click + under the list. Choose Proofly under Recently Requested, or click Choose App… and select it.",
            "Click Choose Apps, add the apps you write in and set each one to Always. With Ask First, Proofly stays quiet.",
        ]
    }

    /// What else the user can choose, and what it means. Nil if there is only a switch.
    public var alternative: String? {
        guard self == .protectionOverride else { return nil }
        return "To use Proofly in every app, click Override System Protections instead. macOS will warn that Proofly can then control your Mac "
            + "and read all your data. Proofly uses this only to read and replace the text you are typing."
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
