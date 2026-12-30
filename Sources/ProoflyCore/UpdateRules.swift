import Foundation

/// Decides from the app's Info.plist whether this copy may look for updates. `build.sh` writes these keys only if it gets a public update key.
public enum UpdateRules {
    /// Sparkle's own defaults are weaker, so a copy without all of these gets no updates at all.
    static let required: [String: NSNumber] = [
        "SUVerifyUpdateBeforeExtraction": true,
        "SURequireSignedFeed": true,
        "SURequireFeedBundleIdentifier": true,
        // Otherwise Sparkle accepts a feed with a wrong signature after 20 days of failures.
        "SUSignedFeedFailureExpirationInterval": 0,
        // Nothing is downloaded before the user agrees, and no installer package can run.
        "SUAllowsAutomaticUpdates": false,
        "SUAllowsPackageUpdates": false,
    ]
    /// These would answer for the user, or offer to send details about the Mac.
    static let forbidden = ["SUEnableAutomaticChecks", "SUEnableSystemProfiling", "SUSendProfileInfo"]

    public static func allowUpdates(_ info: [String: Any]) -> Bool {
        guard let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let feed = (info["SUFeedURL"] as? String).flatMap(URL.init), isSafe(feed, isTest: info["ProoflyTestBuild"] as? Bool == true) else { return false }
        return required.allSatisfy { info[$0.key] as? NSNumber == $0.value } && forbidden.allSatisfy { info[$0] == nil }
    }

    /// Plain HTTP is only for a test build and a server on this Mac.
    private static func isSafe(_ feed: URL, isTest: Bool) -> Bool {
        feed.scheme == "https" && feed.host()?.isEmpty == false || isTest && feed.scheme == "http" && feed.host() == "127.0.0.1"
    }
}

/// Whether the user allowed automatic checks. Only the answer saved by Proofly itself counts: Sparkle's own setting can also come from
/// a launch argument or from settings for all apps, where nobody was asked.
public struct UpdateConsent {
    static let key = "checkForUpdates", sparkleKey = "SUEnableAutomaticChecks"
    private let defaults: UserDefaults
    private let domain: String

    public init(defaults: UserDefaults, domain: String) {
        self.defaults = defaults
        self.domain = domain
    }

    /// Nil until the user answered.
    public var answer: Bool? { defaults.persistentDomain(forName: domain)?[Self.key] as? Bool }
    public func save(_ allowed: Bool) { defaults.set(allowed, forKey: Self.key) }
    public func forgetSparkleSetting() { defaults.removeObject(forKey: Self.sparkleKey) }

    /// A check that the user asked for needs no permission.
    public func allows(byUser: Bool) -> Bool { byUser || answer == true }
}

/// The menu items about updates.
public enum UpdateMenu {
    public enum Action { case showUpdate, check, toggleAutomatic }
    public struct Item: Equatable {
        public let title: String
        public let action: Action
        public let isEnabled: Bool
        public let isOn: Bool

        public init(title: String, action: Action, isEnabled: Bool = true, isOn: Bool = false) {
            self.title = title
            self.action = action
            self.isEnabled = isEnabled
            self.isOn = isOn
        }
    }

    /// `available` is the version that Sparkle found by itself and the user has not seen yet.
    public static func items(available: String?, canCheck: Bool, automatic: Bool) -> [Item] {
        (available.map { [Item(title: "Update Available: Proofly \($0)…", action: .showUpdate)] } ?? []) + [
            Item(title: "Check for Updates…", action: .check, isEnabled: canCheck),
            Item(title: "Check for Updates Automatically", action: .toggleAutomatic, isOn: automatic),
        ]
    }
}
