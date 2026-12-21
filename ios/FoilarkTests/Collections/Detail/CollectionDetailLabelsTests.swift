// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The strings of the collection detail: the catalog has every key, the plurals pick the right form, and the value
/// summary says what Android's `ValueSummary` says.
final class CollectionDetailLabelsTests: XCTestCase {
    func testEveryKeyOfTheScreenIsInTheCatalog() {
        let keys = [
            "collections_all_cards", "collections_edit", "collection_edit_title", "collections_set_unknown", "collections_cards_count",
            "collections_sort_by", "collections_sort_value", "collections_sort_number", "collections_sort_newest",
            "collections_collection_empty", "collections_collection_scan", "collections_all_empty_scan", "collections_no_prices",
            "collections_value_coverage", "collections_quote_not_in_total", "collection_name", "collection_description",
            "collection_name_placeholder", "collection_name_taken", "collection_new_hint", "collection_delete",
            "collection_delete_hint", "collection_save", "cancel",
        ]
        for key in keys {
            XCTAssertNotEqual(NSLocalizedString(key, value: "MISSING", comment: ""), "MISSING", "\(key) is not in Localizable.xcstrings")
        }
    }

    func testAndroidTexts() {
        XCTAssertEqual(PriceLabels.string("collections_edit"), "Edit")
        XCTAssertEqual(PriceLabels.string("collection_edit_title"), "Edit collection")
        XCTAssertEqual(PriceLabels.string("collections_sort_by"), "Sort by")
        XCTAssertEqual(PriceLabels.string("collections_no_prices"), "No prices yet")
        XCTAssertEqual(PriceLabels.string("collections_collection_scan"), "Scan into this collection")
        XCTAssertEqual(PriceLabels.string("collections_all_empty_scan"), "Scan a card")
        XCTAssertEqual(
            PriceLabels.string("collections_collection_empty"),
            "Nothing in here yet. Scan cards straight into it, or pick it in a card's copy sheet."
        )
    }

    func testSortChipsAreLabelledValueNumberNewest() {
        XCTAssertEqual(CollectionDetail.CopySort.allCases.map { PriceLabels.string($0.labelKey) }, ["Value", "Number", "Newest"])
    }

    func testCardsCountPicksTheForm() {
        XCTAssertEqual(CollectionDetail.Labels.cardsCount(1), "1 copy")
        XCTAssertEqual(CollectionDetail.Labels.cardsCount(0), "0 copies")
        XCTAssertEqual(CollectionDetail.Labels.cardsCount(12), "12 copies")
    }

    func testValueCoverageOnlyForAPricedValueThatLeavesCopiesOut() {
        let partial = CollectionValue(amountMinor: 67, source: .tcgplayer, unpricedCopies: 1, pricedCopies: 1)
        XCTAssertEqual(CollectionDetail.Labels.valueCoverage(partial), "1 of 2 copies priced in USD")
        let more = CollectionValue(amountMinor: 24_067, source: .cardmarket, unpricedCopies: 2, pricedCopies: 4)
        XCTAssertEqual(CollectionDetail.Labels.valueCoverage(more), "4 of 6 copies priced in EUR")
        let single = CollectionValue(amountMinor: 67, source: .tcgplayer, unpricedCopies: 0, pricedCopies: 3)
        XCTAssertNil(CollectionDetail.Labels.valueCoverage(single))
        // Without any price it says "No prices yet" instead.
        XCTAssertNil(CollectionDetail.Labels.valueCoverage(CollectionValue(amountMinor: 0, source: .tcgplayer, unpricedCopies: 2)))
        XCTAssertNil(CollectionDetail.Labels.valueCoverage(nil))
    }

    func testValueAmountIsOnlyARealValue() {
        XCTAssertNil(CollectionDetail.Labels.valueAmount(nil))
        XCTAssertNil(CollectionDetail.Labels.valueAmount(CollectionValue(amountMinor: 0, source: .cardmarket, unpricedCopies: 3)))
        let value = CollectionValue(amountMinor: 67, source: .tcgplayer, unpricedCopies: 0, pricedCopies: 1)
        XCTAssertEqual(CollectionDetail.Labels.valueAmount(value), Money.format(67, currency: "USD"))
    }

    func testTheValueLabelNamesTheMarket() {
        let value = CollectionValue(amountMinor: 67, source: .tcgplayer, unpricedCopies: 0, pricedCopies: 1)
        XCTAssertEqual(CollectionDetail.Labels.valueLabel(value), PriceLabels.market(.tcgplayer))
        XCTAssertNil(CollectionDetail.Labels.valueLabel(nil))
    }
}
