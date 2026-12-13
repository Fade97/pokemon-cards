// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `CardDetailImagesTest`, `CopyOrdinalsTest` and the card detail helpers of `CardDetailScreen.kt` and
/// `CollectionsViewModels.kt` (`pricedPrinting`, `ownedHereAndElsewhere`).
final class CardDetailRulesTests: XCTestCase {
    private let set = CardSetEntity(id: "sv03.5", name: "151", series: "SV", language: "en", printedTotal: 165, region: .international)
    private let base = "https://assets.tcgdex.net/en/sv/sv03.5/025"

    private func card(_ language: String = "en", imageUrl: String? = "https://assets.tcgdex.net/en/sv/sv03.5/025", printings: Printings? = nil) -> CardEntity {
        CardEntity(id: "sv03.5-025-\(language)", setId: "sv03.5", localId: "025", name: "Pikachu", language: language, imageUrl: imageUrl,
                   printings: printings)
    }

    private func copy(_ uuid: String, _ language: String = "en", finish: Finish = .normal, id: Int64 = 0) -> CopyWithCard {
        CopyWithCard(
            copy: OwnedCopyEntity(id: id, uuid: uuid, cardId: "sv03.5-025-\(language)", cardLanguage: language, finish: finish, createdAt: .epoch),
            card: card(language),
            set: set
        )
    }

    private func detail(_ copies: CopyWithCard..., imageUrl: String? = "https://assets.tcgdex.net/en/sv/sv03.5/025") -> CardDetail {
        CardDetail(card: card(imageUrl: imageUrl), set: set, prints: [], copies: copies)
    }

    private func photos(_ uuids: String..., preferOwn: Bool = false) -> OwnPhotos {
        OwnPhotos(copyUuids: Set(uuids), preferOwn: preferOwn)
    }

    private func ownPhotoUuid(_ image: DetailImage) -> String? {
        if case let .ownPhoto(copy) = image { return copy.copy.uuid }
        return nil
    }

    // MARK: CardDetailImagesTest

    func testWithoutPhotosTheViewerShowsTheOfficialArtInHighQuality() {
        let images = DetailImages.of(detail(copy("a")), photos: photos())
        XCTAssertEqual(images.images, [.official(url: URL(string: "\(base)/high.webp")!, foil: nil)])
        XCTAssertEqual(images.heroIndex, 0)
    }

    func testOwnPhotosFollowTheOfficialArtTheShownLanguageFirst() {
        let images = DetailImages.of(detail(copy("de1", "de"), copy("en1"), copy("en2")), photos: photos("de1", "en2"))
        guard case .official = images.images[0] else { return XCTFail("official art first") }
        XCTAssertEqual(images.images.dropFirst().map(ownPhotoUuid), ["en2", "de1"])
        XCTAssertEqual(images.images[1].source, .ownPhoto(copyUuid: "en2"))
        // The hero shows the official art unless the user prefers their photos.
        XCTAssertEqual(images.heroIndex, 0)
    }

    func testPreferringOwnPhotosOpensTheViewerOnThePhotoTheHeroShows() throws {
        let images = DetailImages.of(detail(copy("de1", "de"), copy("en1")), photos: photos("de1", "en1", preferOwn: true))
        XCTAssertEqual(images.heroIndex, 1)
        XCTAssertEqual(ownPhotoUuid(images.images[try XCTUnwrap(images.heroIndex)]), "en1")
    }

    func testAnotherLanguagesPhotoNeverStandsInForTheShownPrint() {
        let images = DetailImages.of(detail(copy("de1", "de")), photos: photos("de1", preferOwn: true))
        XCTAssertEqual(images.heroIndex, 0)
        guard case .official = images.images[0] else { return XCTFail("official art first") }
        XCTAssertEqual(ownPhotoUuid(images.images[1]), "de1")
    }

    func testACardWithoutCdnArtShowsTheOwnPhotoAsTheHero() {
        let images = DetailImages.of(detail(copy("a"), imageUrl: nil), photos: photos("a"))
        XCTAssertEqual(images.images.count, 1)
        XCTAssertEqual(images.heroIndex, 0)
        XCTAssertEqual(ownPhotoUuid(images.images[0]), "a")
    }

    func testNoArtAndNoPhotoLeavesNothingToView() {
        let images = DetailImages.of(detail(copy("a"), imageUrl: nil), photos: photos())
        XCTAssertTrue(images.images.isEmpty)
        XCTAssertNil(images.heroIndex)
    }

    func testWithoutArtAnOtherLanguagePhotoStaysAPageWhileTheHeroShowsThePlaceholder() {
        let images = DetailImages.of(detail(copy("de1", "de"), imageUrl: nil), photos: photos("de1", preferOwn: true))
        XCTAssertEqual(images.images.count, 1)
        XCTAssertNil(images.heroIndex)
    }

    func testTheOfficialArtGetsTheTiltLightOnlyForAPrintOwnedAsHoloOrReverseHolo() {
        XCTAssertNil(DetailImages.officialFoil(detail()))
        XCTAssertNil(DetailImages.officialFoil(detail(copy("a"), copy("b", finish: .other))))
        XCTAssertEqual(DetailImages.officialFoil(detail(copy("a"), copy("b", finish: .reverseHolo))), .reverseHolo)
        // Holo wins when both are owned.
        XCTAssertEqual(DetailImages.officialFoil(detail(copy("a", finish: .reverseHolo), copy("b", finish: .holo))), .holo)
    }

    func testAHoloCopyInAnotherLanguageDoesNotLightTheShownPrint() {
        XCTAssertNil(DetailImages.officialFoil(detail(copy("de1", "de", finish: .holo))))
    }

    func testTheLightGoesOnTheOfficialArtAndNeverOnAnOwnPhoto() {
        let images = DetailImages.of(detail(copy("a", finish: .holo)), photos: photos("a"))
        XCTAssertEqual(images.images[0], .official(url: URL(string: "\(base)/high.webp")!, foil: .holo))
        XCTAssertNotNil(ownPhotoUuid(images.images[1]))
        let pages = CardDetailLabels.viewerImages(detail(copy("a", finish: .holo)), images: images)
        XCTAssertEqual(pages.map(\.foil), [.holo, nil])
        XCTAssertEqual(pages.map(\.ownPhoto), [false, true])
    }

    func testACopysPhotoIsFoundByItsUuid() {
        let images = DetailImages.of(detail(copy("a"), copy("b")), photos: photos("b"))
        XCTAssertEqual(images.indexOfPhoto("b"), 1)
        XCTAssertNil(images.indexOfPhoto("a"))
        XCTAssertNil(images.indexOfPhoto("missing"))
    }

    func testTheViewerPagesAreNamedForVoiceOver() {
        let item = copy("a", finish: .holo)
        let detail = detail(item)
        let pages = CardDetailLabels.viewerImages(detail, images: DetailImages.of(detail, photos: photos("a")))
        XCTAssertEqual(pages[0].label, "025/165 Pikachu, 151")
        XCTAssertEqual(pages[0].description, "Card image of 025 Pikachu, 151")
        XCTAssertEqual(pages[1].label, "Your photo, 1×\u{00A0}Holo, Near mint, English")
        XCTAssertEqual(pages[1].key, "photo:a")
    }

    // MARK: CopyOrdinalsTest

    func testOnlyCopiesThatWouldReadTheSameAreNumbered() {
        func numbered(_ id: Int64, condition: Condition = .nearMint, language: String = "en") -> CopyWithCard {
            CopyWithCard(
                copy: OwnedCopyEntity(id: id, cardId: "s-003", cardLanguage: language, condition: condition, createdAt: .epoch),
                card: CardEntity(id: "s-003", setId: "s", localId: "003", name: "Venusaur ex", language: language),
                set: CardSetEntity(id: "s", name: "151", series: "SV", language: "en", printedTotal: 165, region: .international)
            )
        }
        // 1 and 2 match; 3 differs by condition, 4 by language, 5 by its binder (#221).
        let copies = [numbered(1), numbered(2), numbered(3, condition: .lightlyPlayed), numbered(4, language: "de"), numbered(5)]
        let ordinals = CardDetailRules.copyOrdinals(copies, memberships: [5: ["Trade binder"]], zone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(ordinals, [1: 1, 2: 2])
    }

    // MARK: Printing and counts

    func testTheShownPrintIsPricedAsTheUsersCopyInItsLanguageElseAsItsDefaultPrinting() {
        XCTAssertTrue(detail().pricedPrinting == (.normal, .unlimited))
        var holoOnly = detail(copy("de1", "de", finish: .reverseHolo))
        holoOnly.card.printings = Printings.ofKeys(["holo"])
        // Another language's finish never prices the shown print (#250).
        XCTAssertTrue(holoOnly.pricedPrinting == (.holo, .unlimited))
        XCTAssertTrue(detail(copy("en1", finish: .reverseHolo)).pricedPrinting == (.reverseHolo, .unlimited))
    }

    func testCopiesHereAndInOtherLanguagesAreCountedApart() {
        var two = copy("en1")
        two.copy.quantity = 2
        let detail = detail(two, copy("de1", "de"), copy("fr1", "fr"))
        XCTAssertTrue(detail.ownedHereAndElsewhere == (2, 2))
        XCTAssertEqual(CardDetailLabels.ownedParts(here: 2, elsewhere: 2), ["2 copies in your collection", "2 more in other languages"])
        XCTAssertEqual(CardDetailLabels.ownedParts(here: 0, elsewhere: 1), ["1 copy in another language"])
        XCTAssertEqual(CardDetailLabels.ownedParts(here: 1, elsewhere: 0), ["1 copy in your collection"])
        XCTAssertEqual(CardDetailLabels.ownedParts(here: 0, elsewhere: 0), [])
        XCTAssertEqual(CardDetailLabels.copiesHeading(here: 2, elsewhere: 2), "Your copies, all languages (4)")
        XCTAssertEqual(CardDetailLabels.copiesHeading(here: 2, elsewhere: 0), "Your copies (2)")
    }

    func testANewCopyStartsWithTheOnlyFinishTheCardWasPrintedIn() {
        XCTAssertEqual(CardDetailRules.newCopy(of: card(printings: Printings.ofKeys(["holo"]))).finish, .holo)
        XCTAssertEqual(CardDetailRules.newCopy(of: card(printings: Printings.ofKeys(["normal", "reverse"]))).finish, .normal)
        let new = CardDetailRules.newCopy(of: card("de"))
        XCTAssertEqual(new.id, 0)
        XCTAssertEqual(new.cardLanguage, "de")
        XCTAssertEqual(new.edition, .unlimited)
        XCTAssertEqual(new.condition, .nearMint)
    }

    func testACopyRowSaysWhereTheCopyIsAndWhereItCameFrom() {
        let utc = TimeZone(identifier: "UTC")!
        let en = Locale(identifier: "en_US")
        var bought = copy("b")
        bought.copy.purchaseDate = LocalDate(year: 2026, month: 3, day: 12)
        XCTAssertEqual(
            CardDetailLabels.copyMeta(bought, memberships: ["Trade binder"], shownLanguage: "en", ordinal: nil, zone: utc, locale: en),
            [["Trade binder"], ["Bought\u{00A0}Mar\u{00A0}12,\u{00A0}2026"]]
        )
        XCTAssertEqual(
            CardDetailLabels.copyMeta(copy("g", "de"), memberships: [], shownLanguage: "en", ordinal: 2, zone: utc, locale: en),
            [["Not in a binder", "German"], ["Added\u{00A0}Jan\u{00A0}1,\u{00A0}1970", "Copy\u{00A0}2"]]
        )
        XCTAssertEqual(CardDetailLabels.copyLine(bought.copy), "1×\u{00A0}Normal, Near mint")
        var graded = bought.copy
        graded.edition = .firstEdition
        graded.finish = .holo
        graded.grader = .psa
        graded.grade = "9"
        XCTAssertEqual(CardDetailLabels.copyDescription(graded), "1st edition Holo, PSA 9")
    }

    func testANarrowRowStacksAtLargeText() {
        XCTAssertFalse(CardDetailRules.isNarrowRow(width: 411, textScale: 1.3))
        XCTAssertTrue(CardDetailRules.isNarrowRow(width: 360, textScale: 1.3))
        XCTAssertTrue(CardDetailRules.isNarrowRow(width: 393, textScale: 2))
    }
}
