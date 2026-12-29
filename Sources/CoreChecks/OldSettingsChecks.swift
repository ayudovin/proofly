import Foundation
import ProoflyCore

/// Uses made-up settings domains, never Proofly's own. A path as the name keeps their files out of ~/Library/Preferences,
/// where macOS would leave an empty file for each.
func checkOldSettings() {
    let folder = FileManager.default.temporaryDirectory.appending(path: "proofly-checks-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    /// Runs `body` with an old and a new domain, then removes both.
    func with(old: [String: Any], new: [String: Any] = [:], _ body: (_ defaults: UserDefaults, _ saved: () -> NSDictionary, _ launch: () -> Void, _ oldName: String) -> Void) {
        let name = folder.appending(path: UUID().uuidString).path, oldName = name + "-old"
        let defaults = UserDefaults(suiteName: name)!
        defaults.setPersistentDomain(old, forName: oldName)
        defaults.setPersistentDomain(new, forName: name)
        body(defaults, { (defaults.persistentDomain(forName: name) ?? [:]) as NSDictionary },
             { OldSettings.copyOnce(from: oldName, to: defaults, domain: name) }, oldName)
        defaults.removePersistentDomain(forName: oldName)
        defaults.removePersistentDomain(forName: name)
    }
    let settings: [String: Any] = ["enabled": false, "apps": ["com.apple.TextEdit": false, "com.apple.Terminal": true],
                                   "modelPath": "/models/own.gguf", "modelFolder": "/models"]
    // Never change it: it is where version 0.2 saved its settings.
    check("the old settings are those of version 0.2", OldSettings.bundleID == "local.proofly.app")

    let done: [String: Any] = ["copiedOldSettings": true]
    func plus(_ a: [String: Any], _ b: [String: Any]) -> NSDictionary { a.merging(b) { $1 } as NSDictionary }

    with(old: plus(settings, ["NSWindow Frame": "1 2 3 4"]) as! [String: Any]) { defaults, saved, launch, oldName in
        launch()
        check("first launch copies the four old settings and nothing else", saved() == plus(settings, done))
        check("the old settings stay in place", (defaults.persistentDomain(forName: oldName) ?? [:]) as NSDictionary == plus(settings, ["NSWindow Frame": "1 2 3 4"]))

        defaults.set(true, forKey: "enabled")
        defaults.removeObject(forKey: "modelPath")
        launch()
        check("second launch keeps later changes and removed settings",
              saved()["enabled"] as? Bool == true && saved()["modelPath"] == nil && saved()["modelFolder"] as? String == "/models")
    }
    let newer: [String: Any] = ["enabled": true, "apps": ["com.apple.Notes": false]]
    with(old: settings, new: newer) { _, saved, launch, _ in
        launch()
        check("newer settings are not overwritten", saved() == plus(plus(settings, newer) as! [String: Any], done))
    }
    with(old: settings) { defaults, saved, launch, _ in
        defaults.setVolatileDomain(["modelFolder": "/tmp/test"], forName: UserDefaults.argumentDomain)
        launch()
        defaults.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
        check("a launch argument does not stop the copy", saved() == plus(settings, done))
    }
    with(old: [:]) { defaults, saved, launch, oldName in
        launch()
        check("without old settings nothing is copied", saved() == done as NSDictionary)
        defaults.setPersistentDomain(settings, forName: oldName)
        launch()
        check("old settings that appear later are not copied", saved() == done as NSDictionary)
    }
}
