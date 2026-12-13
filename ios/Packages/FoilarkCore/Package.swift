// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FoilarkCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "FoilarkCore", targets: ["FoilarkCore"]),
    ],
    targets: [
        .target(name: "FoilarkCore"),
        .testTarget(name: "FoilarkCoreTests", dependencies: ["FoilarkCore"]),
    ]
)
