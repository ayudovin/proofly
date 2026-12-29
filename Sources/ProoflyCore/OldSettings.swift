import Foundation

/// Proofly was `local.proofly.app` up to version 0.2, and macOS stores settings by bundle ID.
public enum OldSettings {
    public static let bundleID = "local.proofly.app"
    static let keys = ["enabled", "apps", "modelPath", "modelFolder"]
    static let doneKey = "copiedOldSettings"

    /// Copies the old settings the first time only, so a setting the user removes later does not come back.
    /// `domain` is where `defaults` saves. Looking there directly ignores launch arguments such as `-modelFolder`.
    public static func copyOnce(from old: String = bundleID, to defaults: UserDefaults, domain: String) {
        let saved = defaults.persistentDomain(forName: domain) ?? [:]
        guard saved[doneKey] == nil else { return }
        let previous = defaults.persistentDomain(forName: old) ?? [:]
        for key in keys where saved[key] == nil {
            if let value = previous[key] { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: doneKey)
    }
}
