// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of `SortCopiesTest.kt` and `BinderCoversTest.kt` (android `ui/collections`), plus the orders those leave out.
final class CollectionDetailRulesTests: XCTestCase {
    private let set = CardSetEntity(id: "sv03.5", name: "151", series: "SV", language: "en", printedTotal: 165, region: .international)

    private func copy(_ id: Int64, language: String = "en") -> CopyWithCard {
        let cardId = String(format: "sv03.5-%03d", Int(id))
        return CopyWithCard(
            copy: OwnedCopyEntity(id: id, cardId: cardId, cardLanguage: language, createdAt: .epoch),
            card: CardEntity(id: cardId, setId: "sv03.5", localId: String(format: "%03d", Int(id)), name: "Card \(id)", language: language),
            set: set
        )
    }

    private func usd(_ amount: Int64) -> PriceQuote {
        PriceQuote(source: .tcgplayer, variant: .normal, amountMinor: amount, currency: "USD", priceDate: nil, fetchedAt: .epoch)
    }

    private func eur(_ amount: Int64) -> PriceQuote {
        PriceQuote(source: .cardmarket, variant: .normal, amountMinor: amount, currency: "EUR", priceDate: nil, fetchedAt: .epoch)
    }

    private func valueOrder(_ quotes: [Int64: PriceQuote], _ totalCurrency: String?, ids: [Int64] = [1, 2, 3, 4, 5]) -> [Int64] {
        CollectionDetail.sortCopies(ids.map { copy($0) }, sort: .value, quotes: quotes, totalCurrency: totalCurrency).map(\.copy.id)
    }

    // MARK: SortCopiesTest

    func testMixedBinderPutsTheTotalsCurrencyFirstAndDoesNotCompareAcrossCurrencies() {
        // A dollar total: the German copies are priced in euros by Cardmarket.
        let quotes: [Int64: PriceQuote] = [1: usd(67), 2: eur(787), 3: usd(1_250), 4: eur(120), 5: usd(300)]
        XCTAssertEqual(valueOrder(quotes, "USD"), [3, 5, 1, 2, 4])
    }

    func testEuroTotalPutsTheDollarCopiesAfterTheEuroCopies() {
        let quotes: [Int64: PriceQuote] = [1: usd(5_000), 2: eur(787), 3: eur(120)]
        XCTAssertEqual(valueOrder(quotes, "EUR", ids: [1, 2, 3]), [2, 3, 1])
    }

    func testOneCurrencyBinderSortsByAmount() {
        let quotes: [Int64: PriceQuote] = [1: eur(67), 2: eur(787), 3: eur(1_250), 4: eur(120), 5: eur(300)]
        XCTAssertEqual(valueOrder(quotes, "EUR"), [3, 2, 5, 4, 1])
    }

    func testCopiesWithoutAPriceComeLastInTheirListOrder() {
        let quotes: [Int64: PriceQuote] = [2: usd(67), 4: eur(787), 5: usd(300)]
        XCTAssertEqual(valueOrder(quotes, "USD"), [5, 2, 4, 1, 3])
    }

    func testEqualPricesKeepTheirListOrder() {
        let quotes: [Int64: PriceQuote] = [1: usd(100), 2: usd(100), 3: usd(100)]
        XCTAssertEqual(valueOrder(quotes, "USD", ids: [3, 1, 2]), [3, 1, 2])
    }

    func testWithoutATotalCurrencyThePricedCopiesAreGroupedByCurrencyOnly() {
        let quotes: [Int64: PriceQuote] = [1: usd(67), 2: eur(787), 3: usd(1_250)]
        // EUR sorts before USD; the unpriced copies come last.
        XCTAssertEqual(valueOrder(quotes, nil, ids: [1, 2, 3, 4]), [2, 3, 1, 4])
    }

    func testOtherSortsIgnorePrices() {
        let quotes: [Int64: PriceQuote] = [1: usd(67), 2: eur(787)]
        let copies = [copy(2), copy(1)]
        XCTAssertEqual(CollectionDetail.sortCopies(copies, sort: .number, quotes: quotes, totalCurrency: "USD").map(\.copy.id), [1, 2])
        // Created at the same time: the newer row id first.
        XCTAssertEqual(CollectionDetail.sortCopies(copies, sort: .newest, quotes: quotes, totalCurrency: "USD").map(\.copy.id), [2, 1])
    }

    func testNewestIsCreatedAtThenRowIdDescending() {
        func at(_ id: Int64, _ seconds: Int64) -> CopyWithCard {
            var item = copy(id)
            item.copy.createdAt = Instant(epochSeconds: seconds)
            return item
        }
        let sorted = CollectionDetail.sortCopies([at(1, 10), at(2, 30), at(3, 30), at(4, 20)], sort: .newest)
        XCTAssertEqual(sorted.map(\.copy.id), [3, 2, 4, 1])
    }

    func testNumberSortsBySetNameThenCollectorNumberAsSetsListThem() {
        let other = CardSetEntity(id: "base1", name: "Base Set", series: "Base", language: "en", printedTotal: 102, region: .international)
        func item(_ id: Int64, _ localId: String, in set: CardSetEntity) -> CopyWithCard {
            CopyWithCard(
                copy: OwnedCopyEntity(id: id, cardId: "c\(id)", cardLanguage: "en", createdAt: .epoch),
                card: CardEntity(id: "c\(id)", setId: set.id, localId: localId, name: "Card \(id)", language: "en"),
                set: set
            )
        }
        let copies = [
            item(1, "TG05", in: set), item(2, "199", in: set), item(3, "006", in: set), item(4, "25", in: set),
            item(5, "4", in: other), item(6, "GG30", in: set),
        ]
        // "151" before "Base Set"; numbers by value (006 = 6 < 25 < 199), then the rest alphabetically (GG30, TG05).
        XCTAssertEqual(CollectionDetail.sortCopies(copies, sort: .number).map(\.copy.id), [3, 4, 2, 6, 1, 5])
    }

    func testCardCountIsTheSumOfTheQuantities() {
        var two = copy(1)
        two.copy.quantity = 2
        XCTAssertEqual(CollectionDetail.cardCount([two, copy(2), copy(3)]), 4)
        XCTAssertEqual(CollectionDetail.cardCount([]), 0)
    }

    // MARK: BinderCoversTest

    /// Copy `id` of card `number`; copies of one number share the card, and so its art.
    private func coverCopy(_ id: Int64, number: Int? = nil, art: Bool = true, language: String = "en") -> CopyWithCard {
        let number = number ?? Int(id)
        let cardId = String(format: "sv03.5-%03d", number)
        return CopyWithCard(
            copy: OwnedCopyEntity(id: id, uuid: "u-\(id)", cardId: cardId, cardLanguage: language, createdAt: .epoch),
            card: CardEntity(
                id: cardId, setId: "sv03.5", localId: String(format: "%03d", number), name: "Card \(number)", language: language,
                imageUrl: art ? "https://assets.tcgdex.net/en/sv/sv03.5/\(String(format: "%03d", number))" : nil
            ),
            set: set
        )
    }

    func testEmptyBinderHasNoCover() {
        XCTAssertNil(CollectionDetail.binderCover([], pickedUuid: nil, quotes: [:], currency: "EUR"))
        XCTAssertNil(CollectionDetail.binderCover([], pickedUuid: "u-1", quotes: [:], currency: "EUR"))
    }

    func testAutomaticCoverIsTheMostValuableCard() throws {
        let copies = [coverCopy(1), coverCopy(2), coverCopy(3)]
        let cover = try XCTUnwrap(CollectionDetail.binderCover(copies, pickedUuid: nil, quotes: [1: eur(100), 2: eur(4_500), 3: eur(900)], currency: "EUR"))
        XCTAssertEqual(cover.copy.copy.id, 2)
        XCTAssertFalse(cover.picked)
    }

    func testAutomaticCoverNeverComparesAcrossCurrencies() throws {
        // 50 000 USD cents is not "more" than 900 EUR cents: the binder's own currency ranks first, as in its Value sort.
        let cover = try XCTUnwrap(CollectionDetail.binderCover([coverCopy(1), coverCopy(2)], pickedUuid: nil, quotes: [1: usd(50_000), 2: eur(900)], currency: "EUR"))
        XCTAssertEqual(cover.copy.copy.id, 2)
    }

    func testAPricedCardWinsOverAnUnpricedOneWithArt() throws {
        let cover = try XCTUnwrap(CollectionDetail.binderCover([coverCopy(1), coverCopy(2, art: false)], pickedUuid: nil, quotes: [2: eur(10)], currency: "EUR"))
        XCTAssertEqual(cover.copy.copy.id, 2)
    }

    func testWithoutPricesTheFirstCardWithArtInListOrderIsTheCover() throws {
        let copies = [coverCopy(1, art: false), coverCopy(2), coverCopy(3)]
        XCTAssertEqual(CollectionDetail.binderCover(copies, pickedUuid: nil, quotes: [:], currency: "EUR")?.copy.copy.id, 2)
    }

    func testWithoutPricesOrArtTheFirstCardIsTheCover() {
        let copies = [coverCopy(1, art: false), coverCopy(2, art: false)]
        XCTAssertEqual(CollectionDetail.binderCover(copies, pickedUuid: nil, quotes: [:], currency: "EUR")?.copy.copy.id, 1)
    }

    func testThePickedCardWinsOverTheMostValuable() throws {
        let cover = try XCTUnwrap(CollectionDetail.binderCover([coverCopy(1), coverCopy(2)], pickedUuid: "u-1", quotes: [2: eur(4_500)], currency: "EUR"))
        XCTAssertEqual(cover.copy.copy.id, 1)
        XCTAssertTrue(cover.picked)
    }

    func testAPickNoLongerInTheBinderFallsBackToTheAutomaticCover() throws {
        let cover = try XCTUnwrap(CollectionDetail.binderCover([coverCopy(1), coverCopy(2)], pickedUuid: "u-9", quotes: [2: eur(4_500)], currency: "EUR"))
        XCTAssertEqual(cover.copy.copy.id, 2)
        XCTAssertFalse(cover.picked)
    }

    func testChoicesAreOnePerPrintMostValuableFirst() {
        // Copies 1 and 3 are the same card (number 1); 4 is the same number in German, another print.
        let copies = [coverCopy(1, number: 1), coverCopy(2, number: 2), coverCopy(3, number: 1), coverCopy(4, number: 1, language: "de")]
        let choices = CollectionDetail.coverChoices(copies, pickedUuid: nil, quotes: [2: eur(500), 1: eur(100), 3: eur(100)], currency: "EUR")
        XCTAssertEqual(choices.map(\.copy.id), [2, 1, 4])
    }

    func testChoicesKeepThePickedCopyOfItsPrint() {
        let copies = [coverCopy(1, number: 1), coverCopy(2, number: 2), coverCopy(3, number: 1)]
        let choices = CollectionDetail.coverChoices(copies, pickedUuid: "u-3", quotes: [:], currency: "EUR")
        XCTAssertEqual(choices.map(\.copy.id), [3, 2])
    }

    // MARK: Names

    func testBinderNamesDifferingOnlyInCaseOrOuterSpacesAreTheSame() {
        XCTAssertEqual(CollectionDetail.binderNameKey("  Trade Binder "), CollectionDetail.binderNameKey("trade binder"))
        XCTAssertNotEqual(CollectionDetail.binderNameKey("Trade binder"), CollectionDetail.binderNameKey("Trade  binder"))
    }
}
