// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import XCTest

@testable import Foilark

/// Renders every share image as it is exported (1080 × 1920 px, always Pearl light) and the share sheet around it in
/// light and dark, into `$FOILARK_SHOTS_DIR` (CI passes `TEST_RUNNER_FOILARK_SHOTS_DIR`) for the `design-gallery`
/// artifact. Synthetic numbers and names only: no card art is in the repo or on the images (ADR 0009).
@MainActor
final class SetShareScreenshotTests: XCTestCase {
    func testEveryImageIsWrittenAsExported() throws {
        for variant in ShareFixtures.variants {
            let png = try ShareImageRenderer.png(of: SetShareImage(data: variant.data, tab: variant.tab))
            let url = try Shots.directory().appendingPathComponent("share-image-\(variant.name).png")
            try png.write(to: url)
            print("[shots] wrote \(url.path)")
        }
    }

    private func sheet(_ data: SetShareData, tab: SetShareTab, numbers: Bool = false) -> SetShareSheetContent {
        let model = SetShareModel(data: data)
        model.select(tab)
        model.numbersShown = numbers
        return SetShareSheetContent(model: model, onDone: {}, scrollable: false)
    }

    func testTheSheetInLightAndDark() throws {
        let sheets: [(name: String, data: SetShareData, tab: SetShareTab, numbers: Bool)] = [
            ("map", ShareFixtures.partial, .map, false),
            ("map-multilingual-numbers", ShareFixtures.multilingual, .map, true),
            ("certificate", ShareFixtures.certificate, .map, false),
            ("missing-named", ShareFixtures.missingFew, .missing, false),
            ("missing-chips-numbers", ShareFixtures.missingMany, .missing, true),
            ("missing-complete", ShareFixtures.missingComplete, .missing, false),
        ]
        for entry in sheets {
            for scheme in [ColorScheme.light, .dark] {
                try Shots.render("share-sheet-\(entry.name)-\(scheme == .dark ? "dark" : "light")", scheme: scheme) {
                    sheet(entry.data, tab: entry.tab, numbers: entry.numbers)
                }
            }
        }
    }

    func testTheSheetAtALargeTextSize() throws {
        try Shots.render("share-sheet-map-large-text", scheme: .light, textSize: .accessibility2) {
            sheet(ShareFixtures.partial, tab: .map)
        }
    }

    func testTheSheetOnAnIPad() throws {
        try Shots.render("share-sheet-map-ipad", scheme: .light, device: .iPad) {
            SetShareSheetContent(
                model: SetShareModel(data: ShareFixtures.partial), onDone: {}, scrollable: false, fixedWidth: 834, fixedRoom: 700
            )
        }
    }
}
