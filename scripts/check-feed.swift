// Checks a finished update file and its feed the way an installed Proofly would, with the public update key.
//
//   check-feed.swift <appcast.xml> <update file> <public update key> <address of the update file> <version> <build number> <oldest macOS>
import CryptoKit
import Foundation

func stop(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

let given = Array(CommandLine.arguments.dropFirst())
guard given.count == 7 else { stop("Wrong number of arguments.") }
guard let feed = FileManager.default.contents(atPath: given[0]), let update = FileManager.default.contents(atPath: given[1]) else {
    stop("The feed or the update file cannot be read.")
}
guard let bytes = Data(base64Encoded: given[2]), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else {
    stop("The public update key is malformed.")
}
func isSigned(_ data: Data, _ signature: String?) -> Bool {
    guard let signature, let bytes = Data(base64Encoded: signature) else { return false }
    return key.isValidSignature(bytes, for: data)
}

// Sparkle signs the feed up to a comment at its end, which holds the signature and the number of signed bytes.
guard let start = feed.range(of: Data("<!-- sparkle-signatures:".utf8), options: .backwards)?.lowerBound,
      let comment = String(data: feed[start...], encoding: .utf8) else { stop("The feed has no signature.") }
var values: [String: String] = [:]
for line in comment.split(separator: "\n") {
    let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
    if parts.count == 2 { values[parts[0]] = parts[1] }
}
guard values["length"] == String(start), comment.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("-->"),
      comment.components(separatedBy: "-->").count == 2, isSigned(feed[..<start], values["edSignature"])
else { stop("The feed is not signed with the update key in update.env, or was changed.") }

// Only the signed part counts.
guard let document = try? XMLDocument(data: feed[..<start]), let items = try? document.nodes(forXPath: "//item"), items.count == 1,
      let item = items[0] as? XMLElement, item.elements(forName: "enclosure").count == 1 else { stop("The feed must offer exactly one version.") }
let file = item.elements(forName: "enclosure")[0]
func text(_ name: String) -> String? { item.elements(forName: name).first?.stringValue }
for (what, found, wanted) in [
    ("version", text("sparkle:shortVersionString"), given[4]),
    ("build number", text("sparkle:version"), given[5]),
    ("oldest macOS", text("sparkle:minimumSystemVersion"), given[6]),
    ("bundle ID", (try? document.nodes(forXPath: "//*[name()='sparkle:bundleIdentifier']"))?.first?.stringValue, "io.github.ayudovin.proofly"),
    ("address", file.attribute(forName: "url")?.stringValue, given[3]),
    ("size", file.attribute(forName: "length")?.stringValue, String(update.count)),
] where found != wanted { stop("The feed has another \(what) than the release: \(found ?? "none") instead of \(wanted).") }
guard isSigned(update, file.attribute(forName: "sparkle:edSignature")?.stringValue) else {
    stop("The update file is not signed with the update key in update.env, or was changed.")
}
