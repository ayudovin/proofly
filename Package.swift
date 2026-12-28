// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Proofly",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ProoflyCore"),
        .executableTarget(name: "Proofly", dependencies: ["ProoflyCore"]),
        // Plain executable: XCTest is not available with Command Line Tools only.
        .executableTarget(name: "CoreChecks", dependencies: ["ProoflyCore"]),
    ]
)
