// swift-tools-version: 6.0
import PackageDescription

// LiteRT runtime for iOS: the prebuilt xcframework archives Google publishes with each LiteRT release
// (https://github.com/google-ai-edge/LiteRT/releases), mirrored unchanged as assets of this repository's release
// `deps-litert-<version>` so the build does not depend on upstream assets staying in place. The checksums are the
// SHA-256 of the zips (`swift package compute-checksum`) and equal those in Google's LiteRT-Swift manifest for the same
// version. This is the only place that names the LiteRT version; see README.md for how to bump it.
let liteRTVersion = "2.4.1"
let liteRTAssets = "https://github.com/Fade97/pokemon-cards/releases/download/deps-litert-\(liteRTVersion)"

let package = Package(
    name: "FoilarkVision",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "FoilarkVision", targets: ["FoilarkVision"]),
    ],
    dependencies: [
        // Pure recognition logic (index, kNN, 180° check, two-pass, number rerank) and the OpenCV shim.
        .package(path: "../FoilarkCore"),
        .package(path: "../FoilarkCV"),
    ],
    targets: [
        // LiteRT C API (CompiledModel, CPU via XNNPACK), dynamic framework, module `CLiteRT`.
        .binaryTarget(
            name: "CLiteRT",
            url: "\(liteRTAssets)/CLiteRT.xcframework.zip",
            checksum: "e75ec6718f308ee131186f00bcf40d88e9d95d8926f9d9f52fa6edc9d9f43c68"
        ),
        // Metal GPU accelerator plugin; CLiteRT loads it at runtime from the framework's directory.
        .binaryTarget(
            name: "LiteRtMetalAccelerator",
            url: "\(liteRTAssets)/LiteRtMetalAccelerator.xcframework.zip",
            checksum: "eb984375967dac4be077b5d0c008342d8ac987875af71a90d75829738b163ea9"
        ),
        .target(
            name: "FoilarkVision",
            dependencies: [
                "CLiteRT", "LiteRtMetalAccelerator",
                .product(name: "FoilarkCore", package: "FoilarkCore"),
                .product(name: "FoilarkCV", package: "FoilarkCV"),
            ]
        ),
        .testTarget(
            name: "FoilarkVisionTests",
            dependencies: [
                "FoilarkVision",
                .product(name: "FoilarkCore", package: "FoilarkCore"),
                .product(name: "FoilarkCV", package: "FoilarkCV"),
            ],
            resources: [.copy("Resources/reference-embeddings.json")]
        ),
    ]
)
