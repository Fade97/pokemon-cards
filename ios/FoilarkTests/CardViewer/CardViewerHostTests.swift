// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// The card detail's `CardViewerRequest` reaches the viewer unchanged, with the light only on the official art.
@MainActor
final class CardViewerHostTests: XCTestCase {
    private let art = CardViewerImage(
        source: .cdn(URL(string: "https://example.invalid/card/high.webp")!),
        label: "025 Pikachu, 151",
        description: "Card image of 025 Pikachu, 151",
        key: "official",
        foil: .reverseHolo,
        ownPhoto: false
    )

    func testARequestBecomesTheViewersPages() {
        let photo = CardViewerImage(
            source: .ownPhoto(copyUuid: "a"), label: "Your photo", description: "Your photo of 025 Pikachu", key: "photo:a",
            foil: .holo, ownPhoto: true
        )
        let pages = [art, photo].map(CardViewerPage.init)

        XCTAssertEqual(pages[0].source, art.source)
        XCTAssertEqual(pages[0].label, art.label)
        XCTAssertEqual(pages[0].description, art.description)
        XCTAssertEqual(pages[0].key, "official")
        XCTAssertEqual(pages[0].foil, .reverseHolo)
        XCTAssertFalse(pages[0].ownPhoto)
        // Own photos stay as taken (ADR 0015), even if a request asked for a light.
        XCTAssertNil(pages[1].foil)
        XCTAssertTrue(pages[1].ownPhoto)
    }

    func testTheDetailsFinishMapsToTheSameLight() {
        XCTAssertEqual(FoilFinish(CardDetailFoil.holo), .holo)
        XCTAssertEqual(FoilFinish(CardDetailFoil.reverseHolo), .reverseHolo)
    }

    func testTheHostShowsARequestAndIgnoresAnEmptyOne() {
        let model = CardViewerHostModel()
        model.present(CardViewerRequest(images: [], initialPage: 0))
        XCTAssertNil(model.shown)

        model.present(CardViewerRequest(images: [art], initialPage: 0))
        let first = model.shown
        XCTAssertEqual(first?.request.images, [art])
        // Asking again opens a fresh viewer.
        model.present(CardViewerRequest(images: [art], initialPage: 0))
        XCTAssertNotEqual(model.shown?.id, first?.id)
    }
}
