import ProoflyCore

func checkPermission() {
    func page(_ major: Int, _ minor: Int) -> PermissionPage { PermissionPage(major: major, minor: minor) }
    check("macOS 15 and 26 use the Accessibility list", [page(15, 0), page(15, 7), page(26, 0), page(26, 6)].allSatisfy { $0 == .accessibility })
    check("macOS 27.0 to 27.2 use Device Control and Data Access", (0...2).allSatisfy { page(27, $0) == .deviceControl })
    check("macOS 27.3 and later use System & App Protection Override", [page(27, 3), page(27, 10), page(28, 0)].allSatisfy { $0 == .protectionOverride })
    check("the steps name the right list", PermissionPage.allCases.allSatisfy { $0.steps[0].contains($0.name) })
    check("every version opens the list itself", PermissionPage.url.absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    check("only 27.3 explains choosing apps", page(27, 3).steps.contains { $0.contains("Choose Apps") } && page(27, 3).alternative != nil
        && page(27, 2).steps.count == 1 && page(27, 2).alternative == nil)

    // Localizable.loctable of SecurityPrivacyExtension.appex, macOS 27.3.1.
    let text = (page(27, 3).steps + [page(27, 3).alternative ?? ""]).joined(separator: "\n")
    check("27.3 uses the words on the buttons", ["Recently Requested", "Choose App…", "Choose Apps", "Always", "Ask First", "Override System Protections"]
        .allSatisfy(text.contains) && !text.contains("At Any Time"))

    check("macOS adds apps as Ask First, so the steps say to change that", text.contains("Set each one to Always; macOS adds it as Ask First")
        && [AccessStatus.works(in: "Notes"), .notYet(in: "Notes")].allSatisfy { $0.details[1].contains("set") && $0.details[1].contains("to Always; macOS adds it as Ask First") }
        && ![AccessStatus.works(in: "Notes"), .notYet(in: "Notes"), .unknown].flatMap(\.details).joined().contains("Leave"))
    check("older versions have no such setting, so the steps do not name it", [page(26, 0), page(27, 2)]
        .allSatisfy { page in !["Always", "Ask First"].contains(where: page.steps[0].contains) })

    check("without permission nothing is read", TextAccess(trusted: false, allApps: nil) == .denied && TextAccess(trusted: false, allApps: false) == .denied)
    check("older versions allow every app", TextAccess(trusted: true, allApps: nil) == .allApps)
    check("27.3 tells every app from chosen apps", TextAccess(trusted: true, allApps: true) == .allApps && TextAccess(trusted: true, allApps: false) == .chosenApps)
    var asked: [String] = []
    func covers(_ access: TextAccess, _ id: String?) -> Bool { access.covers(id) { asked.append($0); return $0 == "com.apple.TextEdit" } }
    check("full access covers every app without asking about it", covers(.allApps, "com.apple.Notes") && covers(.allApps, nil) && !covers(.denied, "com.apple.TextEdit") && asked.isEmpty)
    check("chosen apps are read, others stay quiet", covers(.chosenApps, "com.apple.TextEdit") && !covers(.chosenApps, "com.apple.Notes") && !covers(.chosenApps, nil))

    // What the setup window says. Only TextEdit is allowed.
    let textEdit = AccessStatus.App(id: "com.apple.TextEdit", name: "TextEdit"), notes = AccessStatus.App(id: "com.apple.Notes", name: "Notes")
    func status(_ access: TextAccess, wanted: AccessStatus.App? = nil, open: [AccessStatus.App] = []) -> AccessStatus {
        AccessStatus(access, wanted: wanted, open: open) { $0 == textEdit.id }
    }
    func words(_ status: AccessStatus) -> String { ([status.title, status.subtitle] + status.details).joined(separator: "\n") }
    check("no open app is known to be allowed: the window does not say ready", [status(.chosenApps), status(.chosenApps, open: [notes])]
        .allSatisfy { $0 == .unknown && !$0.isReady && !words($0).contains("ready") && words($0).contains("Always") })
    let works = status(.chosenApps, open: [notes, textEdit])
    check("one open app is known to be allowed: ready, and names it", works == .works(in: "TextEdit") && works.isReady && works.subtitle.contains("TextEdit") && !words(works).contains("Notes"))
    let left = status(.chosenApps, wanted: notes, open: [textEdit])
    check("opened from an app that is not allowed: says so and asks for Always", left == .notYet(in: "Notes") && !left.isReady
        && !words(left).contains("ready") && left.details[0].contains("Notes is not allowed yet") && left.details[0].contains("must be set to Always"))
    check("opened from an app that is allowed by now: ready", status(.chosenApps, wanted: textEdit) == .works(in: "TextEdit"))
    let all = status(.allApps, wanted: notes, open: [notes])
    check("full access: only says that it is allowed, in any app", all.details == ["Allowed."] && all.subtitle.contains("any app") && all.title == "Proofly is ready"
        && !["Always", "Ask First", "chose", "Notes"].contains(where: words(all).contains))
    check("full access is ready, no access is not", status(.allApps, wanted: notes) == .allApps && status(.allApps).isReady
        && status(.denied, wanted: textEdit, open: [textEdit]) == .denied && !status(.denied).isReady)
}
