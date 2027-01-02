import AppKit
import ProoflyCore

/// `Proofly --permission-check`: checks in which apps Proofly reads text and what the setup window knows, for each answer macOS can give.
/// The answers and the apps are made up, so it needs no permission, contacts no app and shows no window.
@MainActor
enum PermissionCheck {
    private final class OtherApp: NSRunningApplication, @unchecked Sendable {
        private let id: String?
        init(_ id: String?) { self.id = id; super.init() }
        override var bundleIdentifier: String? { id }
        override var localizedName: String? { "Other App" }
        override var processIdentifier: pid_t { -1 }
    }

    static func run() -> Never {
        // Ignores what this user turned on or off, without saving anything.
        UserDefaults.standard.setVolatileDomain(["apps": [String: Bool](), "enabled": true], forName: UserDefaults.argumentDomain)
        let chosen = "local.proofly.check.chosen", other = "local.proofly.check.other", terminal = "com.apple.Terminal"
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "ok  " : "FAIL") \(name)")
            if !ok { failures += 1 }
        }
        func controller(_ access: TextAccess) -> AppController {
            AppController(clipboard: ClipboardLoan(PasteCheck.board),
                          permission: TextPermission(access: { access }, isChosen: { $0 == chosen || $0 == terminal }))
        }
        func reads(_ access: TextAccess, _ id: String?) -> Bool { controller(access).monitor.shouldWatch?(OtherApp(id)) ?? true }
        func offersToAllow(_ access: TextAccess, _ id: String) -> Bool {
            let menu = NSMenu(), app = controller(access)
            app.lastApp = OtherApp(id)
            app.menuNeedsUpdate(menu)
            return menu.items.contains { $0.title == "Allow in Other App…" }
        }

        check("chosen apps only: reads a chosen app", reads(.chosenApps, chosen))
        check("chosen apps only: stays out of other apps", !reads(.chosenApps, other) && !reads(.chosenApps, nil))
        check("chosen apps only: stays out of an app that is off in Proofly", !reads(.chosenApps, terminal))
        check("all apps: reads every app that is on in Proofly", reads(.allApps, other) && reads(.allApps, nil) && !reads(.allApps, terminal))
        check("no permission: reads no other app", !reads(.denied, chosen) && !reads(.denied, other))
        check("Proofly's own window needs no permission", controller(.denied).monitor.shouldWatch?(.current) == true)
        check("the menu offers to allow only an app that was left out", offersToAllow(.chosenApps, other) && !offersToAllow(.chosenApps, chosen)
            && !offersToAllow(.chosenApps, terminal) && !offersToAllow(.allApps, other) && !offersToAllow(.denied, other))
        func firstLine(_ access: TextAccess, _ status: String) -> String? {
            let menu = NSMenu(), app = controller(access)
            app.status = status
            app.menuNeedsUpdate(menu)
            return menu.items.first?.title
        }
        check("the menu does not say ready without permission", firstLine(.denied, "Ready") == "Setup is not finished"
            && firstLine(.chosenApps, "Ready") == "Ready" && firstLine(.allApps, "Ready") == "Ready" && firstLine(.denied, "An error") == "An error")
        func status(_ access: TextAccess, last: String, wanted: String? = nil) -> AccessStatus {
            let app = controller(access)
            app.lastApp = OtherApp(last)
            app.setup.wanted = wanted.map { AccessStatus.App(id: $0, name: "Wanted") }
            app.setup.refresh()
            return app.setup.status
        }
        check("the setup window is ready once an open app is allowed", status(.chosenApps, last: chosen) == .works(in: "Other App"))
        check("the setup window is not ready if no open app is allowed", status(.chosenApps, last: other) == .unknown)
        check("an app that is off in Proofly does not count as working", status(.chosenApps, last: terminal) == .unknown)
        check("the setup window follows the app from the menu", status(.chosenApps, last: chosen, wanted: other) == .notYet(in: "Wanted")
            && status(.chosenApps, last: other, wanted: chosen) == .works(in: "Wanted"))
        PasteCheck.board.releaseGlobally()
        print(failures == 0 ? "All checks passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
