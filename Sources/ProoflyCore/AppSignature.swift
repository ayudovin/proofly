import Foundation
import LightweightCodeRequirements
import Security

/// Compares an app on disk with the signature of the running one.
public struct AppSignature: @unchecked Sendable {
    /// What macOS calls the designated requirement. Without a certificate it names one exact build.
    /// With one, every version signed with the same certificate meets it, such as an update.
    private let requirement: SecRequirement

    public init(requirement: SecRequirement) { self.requirement = requirement }

    /// The signature of this process. Call it at launch and keep the result, because an update or a new build can replace the file later.
    public static func ofRunningApp() throws -> AppSignature {
        var running: SecCode?, file: SecStaticCode?, requirement: SecRequirement?
        try verify(SecCodeCopySelf([], &running))
        try verify(SecCodeCopyStaticCode(running!, [], &file))
        try verify(SecCodeCopyDesignatedRequirement(file!, [], &requirement))
        // macOS reads the requirement from the file. This fails unless the file is still the code that runs.
        try verify(SecCodeCheckValidity(running!, [], requirement))
        return AppSignature(requirement: requirement!)
    }

    /// Checks every file in the app, with its programs and libraries. Takes a moment, so keep it off the main thread.
    /// Returns what macOS has to check when it starts `helper`, a path inside the app.
    public func check(_ app: URL, starting helper: String) throws -> LaunchCodeRequirement {
        let bundle = try Self.code(at: app), program = try Self.code(at: app.appending(path: helper))
        let hash = try Self.details(program).hash
        // No network: macOS could otherwise ask Apple about a certificate.
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate
            | kSecCSRestrictSymlinks | SecCSFlags.noNetworkAccess.rawValue)
        try Self.verify(SecStaticCodeCheckValidity(bundle, flags, requirement))
        try Self.verify(SecStaticCodeCheckValidity(program, flags, nil))
        let signed = try Self.details(program)
        guard signed.hash == hash, signed.certificate == (try Self.details(bundle).certificate) else { throw Self.error(errSecCSReqFailed) }
        return try .allOf { CodeDirectoryHash(hash) }
    }

    private static func code(at url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        try verify(SecStaticCodeCreateWithPath(url as CFURL, [], &code))
        return code!
    }

    private static func details(_ code: SecStaticCode) throws -> (hash: Data, certificate: Data?) {
        var info: CFDictionary?
        try verify(SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info))
        let details = info as? [CFString: Any] ?? [:]
        guard let hash = details[kSecCodeInfoUnique] as? Data else { throw error(errSecCSUnsigned) }
        return (hash, (details[kSecCodeInfoCertificates] as? [SecCertificate])?.first.map { SecCertificateCopyData($0) as Data })
    }

    private static func verify(_ status: OSStatus) throws { if status != errSecSuccess { throw error(status) } }
    private static func error(_ status: OSStatus) -> NSError { NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
}
