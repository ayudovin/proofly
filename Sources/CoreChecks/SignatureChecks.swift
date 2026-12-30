import Foundation
import LightweightCodeRequirements
import ProoflyCore
import Security

/// `CoreChecks --own-signature [other program]`: puts the other program in its own place, then reads its own signature.
func readOwnSignature(replacedBy other: String?) -> Never {
    let own = Bundle.main.executableURL!
    if let other { _ = try! FileManager.default.replaceItemAt(own, withItemAt: URL(fileURLWithPath: other)) }
    exit((try? AppSignature.ofRunningApp()) == nil ? 1 : 0)
}

/// Uses small apps made of copies of this program, without a certificate.
func checkSignature() {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appending(path: "proofly-checks-\(UUID().uuidString)")
    defer { try? files.removeItem(at: folder) }
    let own = Bundle.main.executableURL!, helper = "Contents/Helpers/engine"

    @discardableResult func run(_ program: URL, _ arguments: String..., prepare: (Process) -> Void = { _ in }) -> Bool {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        prepare(process)
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationReason == .exit && process.terminationStatus == 0
    }
    func sign(_ url: URL, as id: String = "test.app") { run(URL(fileURLWithPath: "/usr/bin/codesign"), "--force", "--sign", "-", "--identifier", id, url.path) }
    func app(_ name: String, version: String = "1") -> URL {
        let app = folder.appending(path: "\(name).app")
        for part in ["MacOS", "Helpers", "Resources"] { try! files.createDirectory(at: app.appending(path: "Contents/\(part)"), withIntermediateDirectories: true) }
        for file in ["Contents/MacOS/Test", helper, "Contents/Helpers/library.dylib"] { try! files.copyItem(at: own, to: app.appending(path: file)) }
        try! Data("text".utf8).write(to: app.appending(path: "Contents/Resources/text.txt"))
        let info: NSDictionary = ["CFBundleIdentifier": "test.app", "CFBundleExecutable": "Test", "CFBundlePackageType": "APPL", "CFBundleVersion": version]
        try! info.write(to: app.appending(path: "Contents/Info.plist"))
        sign(app.appending(path: helper), as: "engine")
        sign(app.appending(path: "Contents/Helpers/library.dylib"), as: "library")
        sign(app)
        return app
    }
    func exactBuild(_ app: URL) -> AppSignature {
        var code: SecStaticCode?, requirement: SecRequirement?
        SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        SecCodeCopyDesignatedRequirement(code!, [], &requirement)
        return AppSignature(requirement: requirement!)
    }
    func accepts(_ signature: AppSignature, _ app: URL) -> Bool { (try? signature.check(app, starting: helper)) != nil }

    let first = app("first"), signature = exactBuild(first)
    check("an unchanged app passes", accepts(signature, first))
    let moved = folder.appending(path: "moved.app")
    try! files.copyItem(at: first, to: moved)
    check("a copy of the same app passes", accepts(signature, moved))

    func afterChange(_ name: String, _ change: (URL) -> Void) {
        let copy = folder.appending(path: "\(UUID().uuidString).app")
        try! files.copyItem(at: first, to: copy)
        change(copy)
        check("does not pass: \(name)", !accepts(signature, copy))
    }
    func append(_ file: URL) {
        let handle = try! FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write(Data("x".utf8))
        try! handle.close()
    }
    afterChange("changed program") { append($0.appending(path: helper)) }
    afterChange("changed library") { append($0.appending(path: "Contents/Helpers/library.dylib")) }
    afterChange("changed resource") { append($0.appending(path: "Contents/Resources/text.txt")) }
    afterChange("changed Info.plist") { append($0.appending(path: "Contents/Info.plist")) }
    afterChange("program with another valid signature") { sign($0.appending(path: helper), as: "other") }
    afterChange("library with another valid signature") { sign($0.appending(path: "Contents/Helpers/library.dylib"), as: "other") }
    afterChange("added library") { try! files.copyItem(at: own, to: $0.appending(path: "Contents/Helpers/added.dylib")) }
    afterChange("missing library") { try! files.removeItem(at: $0.appending(path: "Contents/Helpers/library.dylib")) }
    afterChange("link to a program elsewhere") {
        try! files.removeItem(at: $0.appending(path: helper))
        try! files.createSymbolicLink(at: $0.appending(path: helper), withDestinationURL: first.appending(path: helper))
    }
    afterChange("no signature") { run(URL(fileURLWithPath: "/usr/bin/codesign"), "--remove-signature", $0.path) }
    afterChange("no list of files") { try! files.removeItem(at: $0.appending(path: "Contents/_CodeSignature")) }
    afterChange("no app") { try! files.removeItem(at: $0) }

    // Another version. A requirement by name stands in for one by certificate, which would need a key.
    let second = app("second", version: "2")
    check("without a certificate another build does not pass", !accepts(signature, second) && accepts(exactBuild(second), second))
    var byName: SecRequirement?
    SecRequirementCreateWithString("identifier \"test.app\"" as CFString, [], &byName)
    check("with a lasting signature a new version passes", accepts(AppSignature(requirement: byName!), first) && accepts(AppSignature(requirement: byName!), second))

    let program = first.appending(path: helper), requirement = try? signature.check(first, starting: helper)
    check("macOS starts the program that was checked", requirement != nil && run(program, "--own-signature") { $0.launchRequirement = requirement })
    sign(program, as: "other")
    // GitHub's test Macs have System Integrity Protection off, and macOS started any program there.
    let other = run(program, "--own-signature") { $0.launchRequirement = requirement }
    if run(URL(fileURLWithPath: "/bin/sh"), "-c", "csrutil status | grep -q 'status: enabled'") {
        check("macOS does not start another one", run(program, "--own-signature") && !other)
    } else {
        print("skip macOS does not start another one: \(other ? "it did, but" : "it did not, and") System Integrity Protection is off")
    }

    let running = folder.appending(path: "running")
    try! files.copyItem(at: own, to: running)
    check("a running program knows its signature", run(running, "--own-signature"))
    check("but not after its file was replaced", !run(running, "--own-signature", program.path))
}
