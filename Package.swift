// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Proofly",
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "ProoflyCore"),
        .executableTarget(name: "Proofly", dependencies: ["ProoflyCore", "Sparkle"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // Installs updates. The official build, pinned by checksum: the same value is in Sparkle's own Package.swift at the tag 2.11.1,
        // and GitHub shows it next to the file on the release page. To update, change the address and the checksum.
        .binaryTarget(name: "Sparkle",
                      url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
                      checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
        // Plain executable: XCTest is not available with Command Line Tools only.
        .executableTarget(name: "CoreChecks", dependencies: ["ProoflyCore"]),
    ]
)
