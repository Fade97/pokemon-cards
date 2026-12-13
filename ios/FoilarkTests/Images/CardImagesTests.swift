// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Android `CardImagesTest`: the CDN URL, which source a card face uses, and the own-photo lookup.
final class CardImagesTests: XCTestCase {
    private let base = "https://assets.tcgdex.net/en/sv/sv03.5/025"

    func testCdnUrlAppendsTheQualityToTheTcgdexBase() {
        XCTAssertEqual(cardImageUrl(base, quality: .low), "\(base)/low.webp")
        XCTAssertEqual(cardImageUrl("\(base)/", quality: .high), "\(base)/high.webp")
        XCTAssertNil(cardImageUrl(nil, quality: .low))
        XCTAssertNil(cardImageUrl(" ", quality: .low))
    }

    func testOwnPhotoStandsInWhenTheCdnHasNoImageOrWhenPreferred() {
        let url = URL(string: "\(base)/low.webp")!
        XCTAssertEqual(CardImageSource.choose(imageBase: base, ownPhotoCopyUuid: "u1", preferOwnPhoto: false, quality: .low), .cdn(url))
        XCTAssertEqual(CardImageSource.choose(imageBase: base, ownPhotoCopyUuid: "u1", preferOwnPhoto: true, quality: .low), .ownPhoto(copyUuid: "u1"))
        // A JP card TCGdex has no image of: the own photo is the only picture there is.
        XCTAssertEqual(CardImageSource.choose(imageBase: nil, ownPhotoCopyUuid: "u1", preferOwnPhoto: false, quality: .low), .ownPhoto(copyUuid: "u1"))
        XCTAssertEqual(CardImageSource.choose(imageBase: base, ownPhotoCopyUuid: nil, preferOwnPhoto: true, quality: .low), .cdn(url))
    }

    func testACardWithoutImageAndWithoutPhotoIsAPlaceholderAndNeverGetsAnotherSource() {
        for nothing in [nil, "", "  ", "/"] {
            XCTAssertEqual(
                CardImageSource.choose(imageBase: nothing, ownPhotoCopyUuid: nil, preferOwnPhoto: true, quality: .high), .placeholder,
                "imageBase \(String(describing: nothing))"
            )
            XCTAssertEqual(
                CardImageSource.choose(imageBase: nothing, ownPhotoCopyUuid: nil, preferOwnPhoto: false, quality: .low), .placeholder
            )
        }
    }

    func testTheQualityDecidesTheFile() {
        XCTAssertEqual(
            CardImageSource.choose(imageBase: base, ownPhotoCopyUuid: nil, preferOwnPhoto: false, quality: .high),
            .cdn(URL(string: "\(base)/high.webp")!)
        )
        XCTAssertEqual(ImageQuality.low.file, "low.webp")
        XCTAssertEqual(ImageQuality.high.file, "high.webp")
    }

    func testOwnPhotosPicksTheFirstCopyThatHasOne() {
        let photos = OwnPhotos(copyUuids: ["new"], preferOwn: false)
        XCTAssertEqual(photos.firstOf(["old", "new"]), "new")
        XCTAssertNil(photos.of("old"))
        XCTAssertEqual(photos.of("new"), "new")
        XCTAssertNil(photos.firstOf([]))

        let source = photos.source(imageBase: base, copies: ["old", "new"], quality: .low)
        XCTAssertEqual(source, .cdn(URL(string: "\(base)/low.webp")!), "not preferred: the CDN image wins")
        let preferred = OwnPhotos(copyUuids: ["new"], preferOwn: true)
        XCTAssertEqual(preferred.source(imageBase: base, copies: ["old", "new"], quality: .low), .ownPhoto(copyUuid: "new"))
    }
}
