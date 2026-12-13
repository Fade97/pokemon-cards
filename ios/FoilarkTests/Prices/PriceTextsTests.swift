// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The weekly change texts (`WeeklyChangeViews.kt`) and the price alert form and rows (`PriceAlertViews.kt`).
final class PriceTextsTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!
    private let day = LocalDate(year: 2026, month: 11, day: 17)!

    private func change(_ start: Int64, _ end: Int64, covered: Int = 3, priced: Int = 3) -> WeeklyChange {
        WeeklyChange(startMinor: start, endMinor: end, currency: "USD", start: day.minus(days: 7), end: day,
                     coveredCopies: covered, pricedCopies: priced)
    }

    // MARK: Weekly change

    func testProShowsTheSignedAmountAndPercentage() {
        XCTAssertEqual(WeeklyChangeTexts.text(change(1_000, 1_120), locale: en), "7-day price trend +$1.20 (+12%)")
        XCTAssertEqual(WeeklyChangeTexts.text(change(1_000, 880), locale: en), "7-day price trend −$1.20 (−12%)")
        XCTAssertEqual(WeeklyChangeTexts.text(change(1_000, 1_000), locale: en), "7-day price trend: no change")
        // From zero there is no percentage.
        XCTAssertEqual(WeeklyChangeTexts.text(change(0, 50), locale: en), "7-day price trend +$0.50")
    }

    func testFreeShowsOnlyTheDirection() {
        let up = WeeklyDirection(direction: .up, coveredCopies: 2, pricedCopies: 2)
        XCTAssertEqual(WeeklyChangeTexts.text(up), "7-day price trend is up")
        XCTAssertEqual(WeeklyChangeTexts.shortText(up), "7-day price trend is up")
        XCTAssertEqual(WeeklyChangeTexts.description(up), "7-day price trend is up")
        let down = WeeklyDirection(direction: .down, coveredCopies: 1, pricedCopies: 1)
        XCTAssertEqual(WeeklyChangeTexts.text(down), "7-day price trend is down")
        let flat = WeeklyDirection(direction: .flat, coveredCopies: 1, pricedCopies: 1)
        XCTAssertEqual(WeeklyChangeTexts.text(flat), "7-day price trend: no change")
    }

    func testAPartialChangeSaysWhatItCovers() {
        let partial = change(1_000, 1_120, covered: 8, priced: 10)
        XCTAssertEqual(WeeklyChangeTexts.parts(partial, locale: en), ["7-day price trend +$1.20 (+12%)", "8 of 10 priced copies"])
        XCTAssertEqual(
            WeeklyChangeTexts.description(partial, locale: en),
            "7-day price trend up $1.20 (12%), for 8 of 10 priced copies"
        )
        XCTAssertEqual(PriceLabels.plural("weekly_change_covered", 0, 1), "0 of 1 priced copy")
    }

    func testTheShortFormFitsANarrowColumn() {
        XCTAssertEqual(WeeklyChangeTexts.shortText(change(1_000, 1_120), locale: en), "+12% · 7 days")
        XCTAssertEqual(WeeklyChangeTexts.shortText(change(0, 50), locale: en), "+$0.50 · 7 days")
        XCTAssertEqual(WeeklyChangeTexts.shortText(change(500, 500), locale: en), "No change · 7 days")
    }

    func testVoiceOverHearsWordsNotSymbols() {
        XCTAssertEqual(WeeklyChangeTexts.description(change(1_000, 880), locale: en), "7-day price trend down $1.20 (12%)")
        XCTAssertEqual(WeeklyChangeTexts.description(change(5, 5), locale: en), "7-day price trend: no change")
    }

    // MARK: Alert form

    private func quote(_ source: PriceSource, _ variant: PriceVariant, _ amount: Int64) -> PriceQuote {
        PriceQuote(source: source, variant: variant, amountMinor: amount, currency: source.currency, priceDate: nil, fetchedAt: day.startOfDayUTC)
    }

    func testTheFormStartsAtTheMainPriceAndAMarketChoiceTakesItsPrice() throws {
        var draft = try XCTUnwrap(PriceAlertDraft(quotes: [quote(.tcgplayer, .holo, 96), quote(.cardmarket, .normal, 2_450)], locale: en))
        XCTAssertEqual(draft.amount, "0.96")
        XCTAssertEqual(draft.direction, .above)
        XCTAssertEqual(draft.threshold, 96)
        XCTAssertEqual(draft.currentText(locale: en), "Now $0.96 (Holo)")
        draft.selectMarket(1)
        XCTAssertEqual(draft.quote.source, .cardmarket)
        XCTAssertEqual(draft.amount, "24.50")
        XCTAssertEqual(draft.currentText(locale: en), "Now €24.50 (Normal)")
        draft.selectMarket(5)
        XCTAssertEqual(draft.market, 1)
    }

    func testOnlyAPositiveAmountCanBeSaved() throws {
        var draft = try XCTUnwrap(PriceAlertDraft(quotes: [quote(.cardmarket, .normal, 279)], locale: en))
        for (text, expected) in [("24,50", Int64(2_450)), ("24.5", 2_450), ("15", 1_500), (" 1.234,56 ", 123_456)] {
            draft.amount = text
            XCTAssertEqual(draft.threshold, expected, text)
            XCTAssertTrue(draft.isValid, text)
        }
        for text in ["", "0", "0,00", "-5", "abc", "1,2,3x"] {
            draft.amount = text
            XCTAssertNil(draft.threshold, text)
            XCTAssertFalse(draft.isValid, text)
        }
    }

    func testThereIsNoFormWithoutAPrice() {
        XCTAssertNil(PriceAlertDraft(quotes: []))
    }

    func testAnAlertRowSaysTheRuleTheMarketAndWhetherItNotified() {
        var alert = PriceAlert(uuid: "a", cardId: "sv03.5-003", cardLanguage: "en", source: .tcgplayer, variant: .holo, direction: .above,
                               thresholdMinor: 1_500, currency: "USD", createdAt: day.startOfDayUTC)
        XCTAssertEqual(PriceAlertTexts.rule(alert, locale: en), "Rises to $15.00 or more")
        XCTAssertEqual(PriceAlertTexts.details(alert, zone: utc, locale: en), ["TCGplayer market", "Holo"])
        alert.direction = .below
        alert.triggeredAt = day.startOfDayUTC.plus(hours: 7)
        alert.armed = false
        XCTAssertEqual(PriceAlertTexts.rule(alert, locale: en), "Falls to $15.00 or less")
        XCTAssertEqual(
            PriceAlertTexts.details(alert, zone: utc, locale: en).last,
            "Notified on Nov 17, 2026, waits until the price crosses back"
        )
        alert.armed = true
        XCTAssertEqual(PriceAlertTexts.details(alert, zone: utc, locale: en).last, "Last notified on Nov 17, 2026")
    }
}
