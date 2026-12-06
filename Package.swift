// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TerminaPro",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TerminaCore"),
        .executableTarget(name: "TerminaPro", dependencies: ["TerminaCore"]),
        .testTarget(name: "TerminaCoreTests", dependencies: ["TerminaCore"]),
    ],
    swiftLanguageModes: [.v5]
)
