// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "FoilarkCV",
    platforms: [.iOS(.v17)],
    products: [.library(name: "FoilarkCV", targets: ["FoilarkCV"])],
    targets: [
        .binaryTarget(
            name: "opencv2",
            url: "https://github.com/Fade97/pokemon-cards/releases/download/deps-opencv-5.1.0/opencv2-5.1.0.xcframework.zip",
            checksum: "ddbe08eeb047c39902f12ffa31b9ede5982412b1a85584aa04850878f6786baf"
        ),
        .target(
            name: "FoilarkCVShim",
            dependencies: ["opencv2"],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedLibrary("c++"),
                .linkedLibrary("z")
            ]
        ),
        .target(name: "FoilarkCV", dependencies: ["FoilarkCVShim"]),
        .testTarget(name: "FoilarkCVTests", dependencies: ["FoilarkCV"])
    ],
    cxxLanguageStandard: .cxx17
)
