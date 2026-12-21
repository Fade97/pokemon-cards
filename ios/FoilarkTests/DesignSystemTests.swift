// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import XCTest

@testable import Foilark

/// Ports of `CollectorNumberTest`, `JoinedTextTest`, `PearlContrastTest` and the `isReducedMotion` check of
/// `ViewerZoomTest`, plus checks of the bundled font.
final class DesignSystemTests: XCTestCase {
    // MARK: CollectorNumberTest

    func testPadsNumericIdsToTheWidthOfTheTotal() {
        XCTAssertEqual(padCollectorNumber("6", 165), "006")
        XCTAssertEqual(padCollectorNumber("006", 165), "006")
        XCTAssertEqual(padCollectorNumber("25", 99), "025")
        XCTAssertEqual(padCollectorNumber("42", 1006), "0042")
        XCTAssertEqual(padCollectorNumber("7", nil), "007")
        XCTAssertEqual(padCollectorNumber("0", 165), "000")
    }

    func testLeavesNonNumericIdsAlone() {
        XCTAssertEqual(padCollectorNumber("TG05", 30), "TG05")
        XCTAssertEqual(padCollectorNumber("SWSH050", nil), "SWSH050")
        XCTAssertEqual(padCollectorNumber("", 165), "")
    }

    func testNumberWithTotal() {
        XCTAssertEqual(numberWithTotal("6", 165), "006/165")
        XCTAssertEqual(numberWithTotal("22", 0), "022")
        XCTAssertEqual(numberWithTotal("22", nil), "022")
    }

    // MARK: JoinedTextTest

    /// A line fits when it has at most `width` characters.
    private func fitsIn(_ width: Int) -> (String) -> Bool {
        { line in line.count <= width }
    }

    func testEverythingOnOneLineWhenItFits() {
        XCTAssertEqual(
            joinParts([["TCGplayer market", "Holo"]], groupLines: false, fits: fitsIn(40)),
            "TCGplayer market · Holo"
        )
    }

    func testBreaksBetweenFactsNeverAfterADot() {
        XCTAssertEqual(
            joinParts([["Not in a binder", "German", "added Nov 18", "copy 1"]], groupLines: false, fits: fitsIn(26)),
            "Not in a binder · German\nadded Nov 18 · copy 1"
        )
    }

    func testGroupsStartTheirOwnLineWhenTheWholeDoesNotFit() {
        XCTAssertEqual(
            joinParts([["Not in a binder"], ["added Nov 18", "copy 1"]], groupLines: false, fits: fitsIn(30)),
            "Not in a binder\nadded Nov 18 · copy 1"
        )
        XCTAssertEqual(
            joinParts([["Not in a binder"], ["added Nov 18", "copy 1"]], groupLines: false, fits: fitsIn(60)),
            "Not in a binder · added Nov 18 · copy 1"
        )
    }

    func testGroupLinesAlwaysBreakBetweenGroups() {
        XCTAssertEqual(
            joinParts([["3 cards", "$4.10"], ["TCGplayer"]], groupLines: true, fits: fitsIn(60)),
            "3 cards · $4.10\nTCGplayer"
        )
    }

    func testAFactWiderThanTheLineStaysWhole() {
        XCTAssertEqual(
            joinParts([["Trade binder", "German"]], groupLines: false, fits: fitsIn(5)),
            "Trade binder\nGerman"
        )
    }

    // MARK: Motion

    func testReducedMotionIsAnimatorScaleZero() {
        XCTAssertTrue(PearlMotion.isReducedMotion(animatorDurationScale: 0))
        XCTAssertFalse(PearlMotion.isReducedMotion(animatorDurationScale: 0.5))
        XCTAssertFalse(PearlMotion.isReducedMotion(animatorDurationScale: 1))
    }

    // MARK: PearlContrastTest

    private func check(_ name: String, _ foreground: UInt32, _ background: UInt32, _ minimum: Double, file: StaticString = #filePath, line: UInt = #line) {
        let ratio = PearlContrast.ratio(foreground, background)
        XCTAssertGreaterThanOrEqual(
            ratio, minimum, "\(name): \(String(format: "%.2f", ratio)):1 is below \(minimum):1", file: file, line: line
        )
    }

    private func checkScheme(_ theme: String, _ s: PearlScheme) {
        let text = 4.5
        let shape = 3.0
        let surfaces = [s.background, s.surfaceContainerLow, s.surfaceContainer, s.surfaceContainerHigh]
        for (i, bg) in surfaces.enumerated() {
            check("\(theme) onSurface on surface #\(i)", s.onSurface, bg, text)
            check("\(theme) onSurfaceVariant on surface #\(i)", s.onSurfaceVariant, bg, text)
            check("\(theme) primary text on surface #\(i)", s.primary, bg, text)
            check("\(theme) positive on surface #\(i)", s.positive, bg, text)
            check("\(theme) focus ring on surface #\(i)", s.focusRing, bg, shape)
            check("\(theme) missing slot outline on surface #\(i)", s.missingSlotOutline, bg, shape)
        }
        check("\(theme) onPrimary", s.onPrimary, s.primary, text)
        check("\(theme) onPrimaryContainer", s.onPrimaryContainer, s.primaryContainer, text)
        check("\(theme) selected nav icon", s.primary, s.secondaryContainer, shape)
        check("\(theme) selected chip label", s.primary, s.secondaryContainer, text)
        check("\(theme) onSecondaryContainer", s.onSecondaryContainer, s.secondaryContainer, text)
        check("\(theme) onTertiaryContainer", s.onTertiaryContainer, s.tertiaryContainer, text)
        check("\(theme) error on background", s.error, s.background, text)
        check("\(theme) onErrorContainer", s.onErrorContainer, s.errorContainer, text)
        check("\(theme) inverse", s.inverseOnSurface, s.inverseSurface, text)
        check("\(theme) owned slot number", s.onOwnedSlot, s.ownedSlot, text)
        check("\(theme) missing slot number", s.onMissingSlot, s.background, text)
        // Camera: the same in both themes (`CameraColors`).
        check("\(theme) camera text", 0xE8EEEF, 0x101617, text)
        check("\(theme) camera muted", 0xA7B4B8, 0x101617, text)
    }

    func testLightSchemeMeetsContrast() {
        checkScheme("light", .light)
    }

    func testDarkSchemeMeetsContrast() {
        checkScheme("dark", .dark)
    }

    /// The night scheme is its own design, not the daylight one inverted: the surfaces keep Pearl's sea-glass tint.
    func testDarkSurfacesAreTintedNotNeutral() {
        let bg = PearlScheme.dark.background
        let red = (bg >> 16) & 0xFF
        let green = (bg >> 8) & 0xFF
        let blue = bg & 0xFF
        XCTAssertTrue(green > red && blue > red, "dark background should lean blue-green")
        XCTAssertGreaterThan(PearlContrast.luminance(bg), 0.003, "dark background is not black")
    }

    // MARK: Font

    func testSchibstedGroteskIsBundled() {
        XCTAssertTrue(PearlFonts.isAvailable, "SchibstedGrotesk-Variable.ttf is not registered")
        XCTAssertEqual(PearlFonts.uiFont(size: 16, weight: 400).familyName, PearlFonts.familyName)
    }

    func testWeightAxisIsApplied() {
        func width(_ weight: CGFloat) -> CGFloat {
            ("Foilark collection" as NSString).size(withAttributes: [.font: PearlFonts.uiFont(size: 24, weight: weight)]).width
        }
        XCTAssertGreaterThan(width(900), width(400), "a heavier weight should be wider: the wght variation is not applied")
    }

    func testTabularFiguresHaveEqualWidth() {
        func width(_ digit: String, tabular: Bool) -> CGFloat {
            (digit as NSString).size(withAttributes: [.font: PearlFonts.uiFont(size: 40, weight: 700, tabular: tabular)]).width
        }
        XCTAssertEqual(width("1", tabular: true), width("8", tabular: true), accuracy: 0.01)
        XCTAssertNotEqual(width("1", tabular: false), width("8", tabular: false), accuracy: 0.01)
    }

    // MARK: Icons

    func testIconPathsStayInsideTheGrid() {
        for icon in PearlIcon.allCases {
            let bounds = icon.path.boundingRect
            XCTAssertFalse(icon.path.isEmpty,"\(icon) has no path")
            XCTAssertGreaterThanOrEqual(bounds.minX, -0.5, "\(icon)")
            XCTAssertGreaterThanOrEqual(bounds.minY, -0.5, "\(icon)")
            XCTAssertLessThanOrEqual(bounds.maxX, 24.5, "\(icon)")
            XCTAssertLessThanOrEqual(bounds.maxY, 24.5, "\(icon)")
        }
    }

    func testSearchIconCircleHasItsRadius() {
        // `ic_nav_search`: a circle of radius 6.5 around (10.5, 10.5), plus the handle to (21, 21).
        let bounds = SVGPath.path(PearlIcon.navSearch.pathData[0]).boundingRect
        XCTAssertEqual(bounds.minX, 4, accuracy: 0.05)
        XCTAssertEqual(bounds.maxX, 17, accuracy: 0.05)
        XCTAssertEqual(bounds.minY, 4, accuracy: 0.05)
        XCTAssertEqual(bounds.maxY, 17, accuracy: 0.05)
    }
}

/// Renders the gallery in light and dark to PNG files, which the CI job uploads as the `design-gallery` artifact.
/// The folder is `$FOILARK_SHOTS_DIR` (CI passes it as `TEST_RUNNER_FOILARK_SHOTS_DIR`), else `$TMPDIR/foilark-shots`.
@MainActor
final class DesignGalleryScreenshotTests: XCTestCase {
    private func shotsDirectory() throws -> URL {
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

    private func render(_ name: String, scheme: ColorScheme, size: DynamicTypeSize = .large) throws {
        let page = DesignGalleryView(scrollable: false)
            .frame(width: 393)
            .background(Pearl.background)
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: 393, height: nil)
        let image = try XCTUnwrap(renderer.uiImage, "\(name): nothing rendered")
        XCTAssertGreaterThan(image.size.height, 800, "\(name): the gallery should be taller than a screen")
        let data = try XCTUnwrap(image.pngData())
        let url = try shotsDirectory().appendingPathComponent("design-gallery-\(name).png")
        try data.write(to: url)
        print("[design-gallery] wrote \(url.path) (\(Int(image.size.width))x\(Int(image.size.height)) pt)")
    }

    func testRenderGalleryLight() throws {
        try render("light", scheme: .light)
    }

    func testRenderGalleryDark() throws {
        try render("dark", scheme: .dark)
    }

    func testRenderGalleryLargeText() throws {
        try render("light-xxl", scheme: .light, size: .xxxLarge)
    }
}
