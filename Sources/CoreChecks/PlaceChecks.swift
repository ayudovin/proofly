import Foundation
import ProoflyCore

func checkPlace() {
    func warns(_ path: String, readOnly: Bool = false) -> Bool { AppPlace.isTemporary(path: path, isReadOnly: readOnly) }
    check("no warning in Applications or another folder that stays", ["/Applications/Proofly.app", "/Users/me/Applications/Proofly.app", "/Users/me/Proofly/build/Proofly.app",
        "/Volumes/Work/Proofly.app", "/Users/me/tmp/Proofly.app", "/Users/me/private/tmp/Proofly.app"].allSatisfy { !warns($0) })
    check("warns on the disk image", warns("/Volumes/Proofly/Proofly.app", readOnly: true))
    let moved = "/private/var/folders/ab/cd/X/AppTranslocation/0A1B2C3D-0000-0000-0000-000000000000/d/Proofly.app"
    check("warns where macOS opens a downloaded app that was not moved", warns(moved, readOnly: true) && warns(moved))
    check("warns in folders for temporary files", ["/tmp/Proofly.app", "/private/tmp/a/Proofly.app", "/var/tmp/Proofly.app", "/private/var/tmp/Proofly.app",
        "/var/folders/ab/cd/T/Proofly.app", "/private/var/folders/ab/cd/T/Proofly.app"].allSatisfy { warns($0) })
    check("reads from macOS whether the place is read-only", AppPlace.isTemporary(URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
        && !AppPlace.isTemporary(URL(fileURLWithPath: "/Applications")))
}
