import ProoflyCore

func checkPermission() {
    func page(_ major: Int, _ minor: Int) -> PermissionPage { PermissionPage(major: major, minor: minor) }
    check("macOS 15 and 26 use the Accessibility list", [page(15, 0), page(15, 7), page(26, 0), page(26, 6)].allSatisfy { $0 == .accessibility })
    check("macOS 27.0 to 27.2 use Device Control and Data Access", (0...2).allSatisfy { page(27, $0) == .deviceControl })
    check("macOS 27.3 and later use System & App Protection Override", [page(27, 3), page(27, 10), page(28, 0)].allSatisfy { $0 == .protectionOverride })
    check("the steps name the right list", PermissionPage.allCases.allSatisfy { $0.steps[0].contains($0.name) })
    let direct = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    check("older versions still open the list itself", page(15, 0).url.absoluteString == direct && page(27, 2).url.absoluteString == direct)
    check("27.3 opens Privacy & Security, not a guessed page", page(27, 3).url.query == nil)
    check("only 27.3 explains choosing apps", page(27, 3).steps.contains { $0.contains("Choose Apps") } && page(27, 3).alternative != nil
        && page(27, 2).steps.count == 1 && page(27, 2).alternative == nil)

    // Localizable.loctable of SecurityPrivacyExtension.appex, macOS 27.3.1.
    let text = (page(27, 3).steps + [page(27, 3).alternative ?? ""]).joined(separator: "\n")
    check("27.3 uses the words on the buttons", ["Recently Requested", "Choose App…", "Choose Apps", "Always", "Ask First", "Override System Protections"]
        .allSatisfy(text.contains) && !text.contains("At Any Time"))

    check("without permission nothing is read", TextAccess(trusted: false, allApps: nil) == .denied && TextAccess(trusted: false, allApps: false) == .denied)
    check("older versions allow every app", TextAccess(trusted: true, allApps: nil) == .allApps)
    check("27.3 tells every app from chosen apps", TextAccess(trusted: true, allApps: true) == .allApps && TextAccess(trusted: true, allApps: false) == .chosenApps)
    var asked: [String] = []
    func covers(_ access: TextAccess, _ id: String?) -> Bool { access.covers(id) { asked.append($0); return $0 == "com.apple.TextEdit" } }
    check("full access covers every app without asking about it", covers(.allApps, "com.apple.Notes") && covers(.allApps, nil) && !covers(.denied, "com.apple.TextEdit") && asked.isEmpty)
    check("chosen apps are read, others stay quiet", covers(.chosenApps, "com.apple.TextEdit") && !covers(.chosenApps, "com.apple.Notes") && !covers(.chosenApps, nil))
}
