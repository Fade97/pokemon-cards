// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import XCTest

@testable import Foilark

/// Renders the card viewer with synthetic card art (no real card images in the repository): light and dark, the foil
/// light on (holo, reverse holo) and off at a fixed tilt, a failed photo, and an iPad in landscape. Written to
/// `$FOILARK_SHOTS_DIR` (CI: `TEST_RUNNER_FOILARK_SHOTS_DIR`) like the other screenshots. Compare with the viewer on
/// Android (#166, #167).
@MainActor
final class CardViewerScreenshotTests: XCTestCase {
    private static let phone = CGSize(width: 393, height: 852)
    private static let iPadLandscape = CGSize(width: 1194, height: 834)
    private static let tilt = Tilt(x: 0.45, y: -0.15)

    /// A card-shaped test picture: a coloured frame, an "art window" with stripes and circles, text bars. 600 × 838 px
    /// like the CDN's `high.webp`.
    static func syntheticCard(hue: CGFloat = 0.12) -> DecodedImage {
        let size = CGSize(width: 600, height: 838)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(hue: hue, saturation: 0.55, brightness: 0.92, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            let inner = CGRect(x: 24, y: 24, width: 552, height: 790)
            UIColor(white: 0.97, alpha: 1).setFill()
            UIBezierPath(roundedRect: inner, cornerRadius: 18).fill()
            let art = CGRect(x: 48, y: 96, width: 504, height: 340)
            UIColor(hue: hue + 0.5, saturation: 0.45, brightness: 0.55, alpha: 1).setFill()
            cg.fill(art)
            for index in 0..<8 {
                UIColor(hue: hue + CGFloat(index) * 0.06, saturation: 0.5, brightness: 0.8, alpha: 0.55).setFill()
                cg.fillEllipse(in: CGRect(x: 60 + CGFloat(index) * 58, y: 140 + CGFloat(index % 3) * 70, width: 120, height: 120))
            }
            UIColor(white: 0.2, alpha: 1).setFill()
            cg.fill(CGRect(x: 48, y: 48, width: 280, height: 28))
            for row in 0..<6 {
                UIColor(white: 0.35 + CGFloat(row % 2) * 0.2, alpha: 1).setFill()
                cg.fill(CGRect(x: 48, y: 470 + CGFloat(row) * 48, width: row % 2 == 0 ? 504 : 380, height: 20))
            }
        }
        return DecodedImage(cgImage: image.cgImage!)
    }

    private static let artURL = URL(string: "https://example.invalid/card/high.webp")!

    private func pages(foil: FoilFinish?) -> [CardViewerPage] {
        [
            CardViewerPage(
                source: .cdn(Self.artURL), label: "025 Pikachu, 151", description: "Card image of 025 Pikachu, 151",
                key: "official", foil: foil
            ),
            CardViewerPage(
                source: .ownPhoto(copyUuid: "a"), label: "Your photo, 1× Holo, NM, English",
                description: "Your photo of 025 Pikachu, 151, 1× Holo, NM, English", ownPhoto: true
            ),
        ]
    }

    private func viewer(foil: FoilFinish?, page: Int = 0, photoFailed: Bool = false, tilt: Tilt = CardViewerScreenshotTests.tilt) -> CardViewer {
        CardViewer(
            images: pages(foil: foil),
            initialPage: page,
            tilt: FoilTiltState(fixed: tilt),
            preloaded: [
                "official": .loaded(Self.syntheticCard()),
                "photo:a": photoFailed ? .failed : .loaded(Self.syntheticCard(hue: 0.6)),
            ],
            onDismiss: {}
        )
    }

    @discardableResult
    private func render<Content: View>(_ name: String, size: CGSize, scheme: ColorScheme, _ content: Content) throws -> CGImage {
        let page = content
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
            .environment(\.horizontalSizeClass, size.width > 700 ? .regular : .compact)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(size)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertEqual(image.size.width, size.width, accuracy: 1)
        XCTAssertEqual(image.size.height, size.height, accuracy: 1)
        let url = try Shots.directory().appendingPathComponent("\(name).png")
        try XCTUnwrap(image.pngData()).write(to: url)
        print("[shots] wrote \(url.path)")
        return try XCTUnwrap(image.cgImage)
    }

    func testViewerShots() throws {
        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .dark ? "dark" : "light"
            try render("card-viewer-holo-\(suffix)", size: Self.phone, scheme: scheme, viewer(foil: .holo))
            try render("card-viewer-plain-\(suffix)", size: Self.phone, scheme: scheme, viewer(foil: nil))
        }
        try render("card-viewer-reverse-holo-light", size: Self.phone, scheme: .light, viewer(foil: .reverseHolo))
        try render("card-viewer-holo-rest-light", size: Self.phone, scheme: .light, viewer(foil: .holo, tilt: .rest))
        try render("card-viewer-photo-light", size: Self.phone, scheme: .light, viewer(foil: .holo, page: 1))
        try render("card-viewer-photo-failed-dark", size: Self.phone, scheme: .dark, viewer(foil: nil, page: 1, photoFailed: true))
        try render("card-viewer-ipad-landscape-holo-dark", size: Self.iPadLandscape, scheme: .dark, viewer(foil: .holo))
    }

    /// The light only ever brightens the art (screen blend), more at full tilt than at rest, and not at all without a
    /// foil finish.
    func testTheFoilLightBrightensTheArt() throws {
        let size = CGSize(width: 300, height: 419)
        let art = Self.syntheticCard()
        func card(_ finish: FoilFinish?, tilt: Tilt) -> some View {
            ZStack {
                Image(decorative: art.cgImage, scale: 1).resizable()
                if let finish { FoilLightLayer(finish: finish, tilt: FoilTiltState(fixed: tilt)) }
            }
            .compositingGroup()
        }
        let plain = try meanLuminance(render("foil-layer-off", size: size, scheme: .light, card(nil, tilt: .rest)))
        let rest = try meanLuminance(render("foil-layer-holo-rest", size: size, scheme: .light, card(.holo, tilt: .rest)))
        // x + y = 0 keeps the band where it is at rest: only its strength and the glare change.
        let tilted = try meanLuminance(render("foil-layer-holo-tilted", size: size, scheme: .light, card(.holo, tilt: Tilt(x: 0.4, y: -0.4))))
        let reverse = try meanLuminance(render("foil-layer-reverse-rest", size: size, scheme: .light, card(.reverseHolo, tilt: .rest)))
        XCTAssertGreaterThan(rest, plain + 0.5, "the holo light at rest lightens the card")
        XCTAssertGreaterThan(reverse, plain, "the reverse holo light lightens the card")
        XCTAssertGreaterThan(rest, reverse, "holo is stronger than reverse holo")
        XCTAssertGreaterThan(tilted, rest, "a tilt strengthens the light and adds the glare")
    }

    /// Average brightness 0…255 of an image, from a small grey copy.
    private func meanLuminance(_ image: CGImage) throws -> Double {
        let width = 64
        let height = 64
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )
        )
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try XCTUnwrap(context.data)
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: context.bytesPerRow * height)
        var sum = 0
        for row in 0..<height {
            for column in 0..<width { sum += Int(pixels[row * context.bytesPerRow + column]) }
        }
        return Double(sum) / Double(width * height)
    }
}
