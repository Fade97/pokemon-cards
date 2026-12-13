// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

private func current(_ cardId: String, _ source: PriceSource, _ variant: PriceVariant, _ trend: Int64) -> CachedPriceEntity {
    CachedPriceEntity(cardId: cardId, source: source, variant: variant, currency: source.currency, trend: trend, low: nil, avg: nil,
                      priceDate: nil, fetchedAt: .epoch)
}

private func quote(_ source: PriceSource, _ variant: PriceVariant, _ amount: Int64) -> PriceQuote {
    PriceQuote(source: source, variant: variant, amountMinor: amount, currency: source.currency, priceDate: nil, fetchedAt: .epoch)
}

/// Port of android `data/prices/WeeklyPriceChangeTest.kt`.
final class WeeklyPriceChangeTests: XCTestCase {
    private let today = fxDay("2026-11-19")

    private func history(_ cardId: String, _ source: PriceSource = .cardmarket, _ variant: PriceVariant = .normal, _ points: (String, Int64?)...) -> [PriceHistoryEntity] {
        fxHistoryRows(cardId, source, variant, points)
    }

    func testQuoteComparesTheNewestDayWithSevenDaysEarlier() {
        let rows = history("a-1", .cardmarket, .normal, ("2026-11-11", 90), ("2026-11-12", 100), ("2026-11-15", 105), ("2026-11-19", 120))
        let change = WeeklyPriceChange.ofQuote(rows, quote: quote(.cardmarket, .normal, 120), today: today)!
        XCTAssertEqual(change.startMinor, 100)
        XCTAssertEqual(change.endMinor, 120)
        XCTAssertEqual(change.deltaMinor, 20)
        XCTAssertEqual(change.direction, .up)
        XCTAssertEqual(change.start, fxDay("2026-11-12"))
        XCTAssertEqual(change.end, fxDay("2026-11-19"))
        XCTAssertEqual(change.currency, "EUR")
        XCTAssertFalse(change.partial)
    }

    func testQuoteFallingAndFlat() {
        let down = history("a-1", .cardmarket, .normal, ("2026-11-11", 200), ("2026-11-18", 150))
        XCTAssertEqual(WeeklyPriceChange.ofQuote(down, quote: quote(.cardmarket, .normal, 150), today: today)?.direction, .down)
        let flat = history("a-1", .cardmarket, .normal, ("2026-11-11", 150), ("2026-11-18", 150))
        let change = WeeklyPriceChange.ofQuote(flat, quote: quote(.cardmarket, .normal, 150), today: today)!
        XCTAssertEqual(change.direction, .flat)
        XCTAssertEqual(change.deltaMinor, 0)
    }

    func testQuoteSkippedDaysCarryOverAtMostThreeDays() {
        let near = history("a-1", .cardmarket, .normal, ("2026-11-10", 100), ("2026-11-19", 110))
        XCTAssertEqual(WeeklyPriceChange.ofQuote(near, quote: quote(.cardmarket, .normal, 110), today: today)?.startMinor, 100)
        let far = history("a-1", .cardmarket, .normal, ("2026-11-08", 100), ("2026-11-19", 110))
        XCTAssertNil(WeeklyPriceChange.ofQuote(far, quote: quote(.cardmarket, .normal, 110), today: today))
    }

    func testQuoteLessThanAWeekOfHistoryShowsNothing() {
        let rows = history("a-1", .cardmarket, .normal, ("2026-11-15", 100), ("2026-11-19", 110))
        XCTAssertNil(WeeklyPriceChange.ofQuote(rows, quote: quote(.cardmarket, .normal, 110), today: today))
        XCTAssertNil(WeeklyPriceChange.ofQuote([], quote: quote(.cardmarket, .normal, 110), today: today))
    }

    func testQuoteStaleHistoryShowsNothing() {
        let rows = history("a-1", .cardmarket, .normal, ("2026-11-07", 100), ("2026-11-14", 110))
        XCTAssertNil(WeeklyPriceChange.ofQuote(rows, quote: quote(.cardmarket, .normal, 110), today: today))
    }

    func testQuoteFollowsTheQuotedPrintingAndMarketOnly() {
        let rows = history("a-1", .cardmarket, .normal, ("2026-11-12", 100), ("2026-11-19", 300))
            + history("a-1", .cardmarket, .reverseHolo, ("2026-11-12", 500), ("2026-11-19", 400))
            + history("a-1", .tcgplayer, .normal, ("2026-11-12", 900), ("2026-11-19", 990))
        let holo = WeeklyPriceChange.ofQuote(rows, quote: quote(.cardmarket, .reverseHolo, 400), today: today)!
        XCTAssertEqual([holo.startMinor, holo.endMinor], [500, 400])
        let usd = WeeklyPriceChange.ofQuote(rows, quote: quote(.tcgplayer, .normal, 990), today: today)!
        XCTAssertEqual(usd.currency, "USD")
        XCTAssertEqual([usd.startMinor, usd.endMinor], [900, 990])
    }

    func testQuoteAcrossAMonthBoundary() {
        let rows = history("a-1", .cardmarket, .normal, ("2026-10-29", 100), ("2026-11-05", 130))
        let change = WeeklyPriceChange.ofQuote(rows, quote: quote(.cardmarket, .normal, 130), today: fxDay("2026-11-05"))!
        XCTAssertEqual([change.startMinor, change.endMinor], [100, 130])
    }

    func testCopiesSumTimesQuantityAndCountWhatIsCovered() {
        let prices = [
            "a-1": [current("a-1", .cardmarket, .normal, 120)],
            "a-2": [current("a-2", .cardmarket, .normal, 50)],
            "a-3": [current("a-3", .cardmarket, .normal, 80)],
        ]
        let history = [
            "a-1": self.history("a-1", .cardmarket, .normal, ("2026-11-12", 100), ("2026-11-19", 120)),
            "a-2": self.history("a-2", .cardmarket, .normal, ("2026-11-12", 60), ("2026-11-19", 50)),
            // a-3 is new on the market: no price a week ago.
            "a-3": self.history("a-3", .cardmarket, .normal, ("2026-11-17", 80), ("2026-11-19", 80)),
        ]
        let copies = [fxCopy("a-1", quantity: 2), fxCopy("a-2"), fxCopy("a-3"), fxCopy("a-unpriced")]

        let change = WeeklyPriceChange.ofCopies(copies, pricesByCard: prices, historyByCard: history, source: .cardmarket, today: today)!

        XCTAssertEqual(change.startMinor, 2 * 100 + 60)
        XCTAssertEqual(change.endMinor, 2 * 120 + 50)
        XCTAssertEqual(change.direction, .up)
        XCTAssertEqual(change.coveredCopies, 3)
        XCTAssertEqual(change.pricedCopies, 4)
        XCTAssertTrue(change.partial)
    }

    func testCopiesNothingWhenTheCoveredCopiesHoldLessThanHalfTheValue() {
        let prices = ["bulk": [current("bulk", .cardmarket, .normal, 10)], "chase": [current("chase", .cardmarket, .normal, 5000)]]
        var history = [
            "bulk": self.history("bulk", .cardmarket, .normal, ("2026-11-12", 8), ("2026-11-19", 10)),
            "chase": self.history("chase", .cardmarket, .normal, ("2026-11-18", 5000), ("2026-11-19", 5000)),
        ]
        let copies = [fxCopy("bulk", quantity: 30), fxCopy("chase")]
        XCTAssertNil(WeeklyPriceChange.ofCopies(copies, pricesByCard: prices, historyByCard: history, source: .cardmarket, today: today))
        history["chase"] = self.history("chase", .cardmarket, .normal, ("2026-11-12", 4000), ("2026-11-19", 5000))
        XCTAssertEqual(WeeklyPriceChange.ofCopies(copies, pricesByCard: prices, historyByCard: history, source: .cardmarket, today: today)?.coveredCopies, 31)
    }

    func testCopiesFollowTheirCurrentPricesPrinting() {
        let prices = ["a-1": [current("a-1", .cardmarket, .normal, 100), current("a-1", .cardmarket, .reverseHolo, 400)]]
        let history = ["a-1": self.history("a-1", .cardmarket, .normal, ("2026-11-12", 100), ("2026-11-19", 200))
            + self.history("a-1", .cardmarket, .reverseHolo, ("2026-11-12", 500), ("2026-11-19", 400))]
        let change = WeeklyPriceChange.ofCopies([fxCopy("a-1", finish: .reverseHolo)], pricesByCard: prices, historyByCard: history,
                                                source: .cardmarket, today: today)!
        XCTAssertEqual([change.startMinor, change.endMinor], [500, 400])
        XCTAssertEqual(change.direction, .down)
    }

    func testCopiesNeverMixCurrencies() {
        let prices = ["a-1": [current("a-1", .tcgplayer, .normal, 100), current("a-1", .cardmarket, .normal, 90)]]
        let history = ["a-1": self.history("a-1", .tcgplayer, .normal, ("2026-11-12", 80), ("2026-11-19", 100))
            + self.history("a-1", .cardmarket, .normal, ("2026-11-12", 50), ("2026-11-19", 90))]
        let change = WeeklyPriceChange.ofCopies([fxCopy("a-1", "en"), fxCopy("a-1", "de")], pricesByCard: prices,
                                                historyByCard: history, source: .tcgplayer, today: today)!
        XCTAssertEqual(change.currency, "USD")
        XCTAssertEqual([change.startMinor, change.endMinor], [80, 100])
        XCTAssertEqual(change.coveredCopies, 1)
        XCTAssertEqual(change.pricedCopies, 1)
    }

    func testCopiesNothingWhenNoCopyHasAWeek() {
        let prices = ["a-1": [current("a-1", .cardmarket, .normal, 100)]]
        let history = ["a-1": self.history("a-1", .cardmarket, .normal, ("2026-11-18", 100), ("2026-11-19", 100))]
        XCTAssertNil(WeeklyPriceChange.ofCopies([fxCopy("a-1")], pricesByCard: prices, historyByCard: history, source: .cardmarket, today: today))
        XCTAssertNil(WeeklyPriceChange.ofCopies([fxCopy("a-1")], pricesByCard: prices, historyByCard: [:], source: .cardmarket, today: today))
        XCTAssertNil(WeeklyPriceChange.ofCopies([], pricesByCard: prices, historyByCard: history, source: .cardmarket, today: today))
    }

    func testCopiesEndOnTheNewestDayOfAnyCard() {
        let prices = ["a-1": [current("a-1", .cardmarket, .normal, 120)], "a-2": [current("a-2", .cardmarket, .normal, 70)]]
        let history = [
            "a-1": self.history("a-1", .cardmarket, .normal, ("2026-11-12", 100), ("2026-11-19", 120)),
            "a-2": self.history("a-2", .cardmarket, .normal, ("2026-11-12", 60), ("2026-11-17", 70)),
        ]
        let change = WeeklyPriceChange.ofCopies([fxCopy("a-1"), fxCopy("a-2")], pricesByCard: prices, historyByCard: history,
                                                source: .cardmarket, today: today)!
        XCTAssertEqual(change.end, fxDay("2026-11-19"))
        XCTAssertEqual([change.startMinor, change.endMinor], [160, 190])
        XCTAssertEqual(change.coveredCopies, 2)
    }

    func testFromCoversTheWeekAndTheGap() {
        XCTAssertEqual(WeeklyPriceChange.from(today), fxDay("2026-11-09"))
    }
}

/// Port of android `data/prices/WeeklyDirectionTest.kt`: the free weekly direction (#186).
final class WeeklyDirectionTests: XCTestCase {
    private let today = fxDay("2026-11-19")

    private func price(_ cardId: String, _ source: PriceSource, _ variant: PriceVariant, _ trend: Int64?, _ weekAgo: Int64?,
                       _ weekAgoDate: String? = "2026-11-12") -> CachedPriceEntity {
        CachedPriceEntity(cardId: cardId, source: source, variant: variant, currency: source.currency, trend: trend, low: nil, avg: nil,
                          priceDate: nil, fetchedAt: .epoch, weekAgoMinor: weekAgo, weekAgoDate: weekAgoDate.map(fxDay))
    }

    func testQuoteUpDownAndFlatWithoutAmounts() {
        func direction(_ weekAgo: Int64, _ now: Int64) -> WeeklyDirection? {
            WeeklyPriceChange.directionOfQuote([price("a-1", .cardmarket, .normal, now, weekAgo)], quote: quote(.cardmarket, .normal, now), today: today)
        }
        XCTAssertEqual(direction(100, 120), WeeklyDirection(direction: .up, coveredCopies: 1, pricedCopies: 1))
        XCTAssertEqual(direction(120, 100), WeeklyDirection(direction: .down, coveredCopies: 1, pricedCopies: 1))
        XCTAssertEqual(direction(100, 100), WeeklyDirection(direction: .flat, coveredCopies: 1, pricedCopies: 1))
    }

    func testQuoteFollowsTheQuotedMarketAndPrinting() {
        let prices = [
            price("a-1", .cardmarket, .normal, 90, 100),
            price("a-1", .cardmarket, .reverseHolo, 300, 200),
            price("a-1", .tcgplayer, .normal, 80, nil, nil),
        ]
        XCTAssertEqual(WeeklyPriceChange.directionOfQuote(prices, quote: quote(.cardmarket, .reverseHolo, 300), today: today)?.direction, .up)
        XCTAssertEqual(WeeklyPriceChange.directionOfQuote(prices, quote: quote(.cardmarket, .normal, 90), today: today)?.direction, .down)
        XCTAssertNil(WeeklyPriceChange.directionOfQuote(prices, quote: quote(.tcgplayer, .normal, 80), today: today))
    }

    func testQuoteStaleFilesShowNothing() {
        let stale = [price("a-1", .cardmarket, .normal, 120, 100, "2026-11-08")]
        XCTAssertNil(WeeklyPriceChange.directionOfQuote(stale, quote: quote(.cardmarket, .normal, 120), today: today))
        let recent = [price("a-1", .cardmarket, .normal, 120, 100, "2026-11-09")]
        XCTAssertEqual(WeeklyPriceChange.directionOfQuote(recent, quote: quote(.cardmarket, .normal, 120), today: today)?.direction, .up)
    }

    func testCopiesSumsQuantitiesInTheListMarket() {
        let prices = ["a-1": [price("a-1", .cardmarket, .normal, 90, 100)], "a-2": [price("a-2", .cardmarket, .normal, 75, 50)]]
        let direction = WeeklyPriceChange.directionOfCopies([fxCopy("a-1", quantity: 3), fxCopy("a-2")], pricesByCard: prices,
                                                            source: .cardmarket, today: today)!
        XCTAssertEqual(direction.direction, .down)
        XCTAssertEqual(direction.coveredCopies, 4)
        XCTAssertEqual(direction.pricedCopies, 4)
        XCTAssertFalse(direction.partial)
    }

    func testCopiesPartialCoverageAtLeastHalfTheValue() {
        var prices = ["a-1": [price("a-1", .cardmarket, .normal, 100, 80)], "a-2": [price("a-2", .cardmarket, .normal, 60, nil, nil)]]
        let direction = WeeklyPriceChange.directionOfCopies([fxCopy("a-1"), fxCopy("a-2")], pricesByCard: prices, source: .cardmarket, today: today)!
        XCTAssertEqual(direction.direction, .up)
        XCTAssertEqual(direction.coveredCopies, 1)
        XCTAssertEqual(direction.pricedCopies, 2)
        XCTAssertTrue(direction.partial)

        prices["a-2"] = [price("a-2", .cardmarket, .normal, 5000, nil, nil)]
        let bulk = Array(repeating: fxCopy("a-1"), count: 30)
        XCTAssertNil(WeeklyPriceChange.directionOfCopies(bulk + [fxCopy("a-2")], pricesByCard: prices, source: .cardmarket, today: today))
    }

    func testCopiesNeverMixCurrencies() {
        let prices = ["a-1": [price("a-1", .tcgplayer, .normal, 100, 80), price("a-1", .cardmarket, .normal, 50, 900)]]
        let copies = [fxCopy("a-1"), fxCopy("a-1", "de")]
        let dollars = WeeklyPriceChange.directionOfCopies(copies, pricesByCard: prices, source: .tcgplayer, today: today)!
        XCTAssertEqual(dollars.direction, .up)
        XCTAssertEqual(dollars.pricedCopies, 1)
        let euros = WeeklyPriceChange.directionOfCopies(copies, pricesByCard: prices, source: .cardmarket, today: today)!
        XCTAssertEqual(euros.direction, .down)
        XCTAssertEqual(euros.pricedCopies, 2)
    }

    func testCopiesFollowTheQuotedPrinting() {
        let prices = ["a-1": [price("a-1", .cardmarket, .normal, 100, 120), price("a-1", .cardmarket, .reverseHolo, 300, 100)]]
        XCTAssertEqual(WeeklyPriceChange.directionOfCopies([fxCopy("a-1", finish: .holo)], pricesByCard: prices, source: .cardmarket, today: today)?.direction, .down)
    }

    func testCopiesNothingWithoutWeekAgoPrices() {
        let prices = ["a-1": [price("a-1", .cardmarket, .normal, 100, nil, nil)]]
        XCTAssertNil(WeeklyPriceChange.directionOfCopies([fxCopy("a-1")], pricesByCard: prices, source: .cardmarket, today: today))
        XCTAssertNil(WeeklyPriceChange.directionOfCopies([], pricesByCard: prices, source: .cardmarket, today: today))
    }
}
