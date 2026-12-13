// swift-tools-version: 6.0
import PackageDescription

// Pure Swift core: Foundation only, Swift 6 language mode, builds and tests on Linux (ADR 0017, ios/AGENTS.md).
let package = Package(
    name: "FoilarkCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FoilarkCore", targets: ["FoilarkCore"]),
    ],
    targets: [
        .target(name: "FoilarkCore", exclude: ["README.md"]),
        .testTarget(name: "FoilarkCoreTests", dependencies: ["FoilarkCore"]),
    ],
    swiftLanguageModes: [.v6]
)
