// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import XCTest

@testable import Foilark

/// Renders a screen to a PNG for the `design-gallery` artifact, to compare with `design/screenshots/pearl-101/` of the
/// Android app. The folder is `$FOILARK_SHOTS_DIR` (CI passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else
/// `$TMPDIR/foilark-shots`.
///
/// `ImageRenderer` draws no scroll views, so a screen is laid out at its full height (`scrollable: false`) and the
/// image is as tall as the screen is long.
@MainActor
enum Shots {
    enum Device {
        case iPhone, iPad

        var width: CGFloat {
            switch self {
            case .iPhone: 393
            case .iPad: 834
            }
        }
    }

    static func directory() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let directory: URL
        if let custom = environment["FOILARK_SHOTS_DIR"], !custom.isEmpty {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("foilark-shots")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Draws `content` at `device`'s width and as tall as it is, and writes `<name>.png`.
    static func render<Content: View>(
        _ name: String,
        scheme: ColorScheme,
        device: Device = .iPhone,
        textSize: DynamicTypeSize = .large,
        @ViewBuilder content: () -> Content
    ) throws {
        let page = content()
            .frame(width: device.width)
            .fixedSize(horizontal: false, vertical: true)
            .background(Pearl.background)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.horizontalSizeClass, device == .iPad ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: device.width, height: nil)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, device.width, accuracy: 1)
        XCTAssertGreaterThan(image.size.height, 100, "\(name): the screen has no height")
        let data = try XCTUnwrap(image.pngData())
        let url = try directory().appendingPathComponent("\(name).png")
        try data.write(to: url)
        print("[shots] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }
}
