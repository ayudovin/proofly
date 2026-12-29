import ApplicationServices
import ProoflyCore

/// Asks macOS what the user allowed. Never shows a prompt.
extension TextAccess {
    static var current: TextAccess {
        TextAccess(trusted: AXIsProcessTrusted(), allApps: allApplications.flatMap(isTrusted(for:)))
    }

    /// Ask this before any request to another app: one that refused Proofly once may keep refusing after the user allows it.
    static func covers(_ bundleID: String?) -> Bool {
        current.covers(bundleID) { isTrusted(for: $0) ?? false }
    }

    /// Nil before macOS 27.3, which cannot limit access to some apps.
    private static func isTrusted(for target: String) -> Bool? {
        targetKey.map { AXIsProcessTrustedWithOptions([$0: target] as CFDictionary) }
    }

    // New in macOS 27.3. Looked up at run time, so that Proofly builds with older SDKs and starts on older systems.
    private static let targetKey = constant("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let allApplications = constant("kAXTrustedCheckTargetAllApplications")

    private static func constant(_ name: String) -> String? {
        let everyLibrary = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        return dlsym(everyLibrary, name)?.assumingMemoryBound(to: CFString.self).pointee as String?
    }
}
