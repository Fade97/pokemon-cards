// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// Port of android `data/collections/RecapTest.kt`.
final class RecapTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let set = CardSetEntity(id: "s", name: "151", series: "SV", language: "en", printedTotal: 3, region: .international)
    private let november = RecapPeriod.month(fxMonth(2026, 11))

    private func copy(_ localId: String, _ dayText: String, language: String = "en", quantity: Int = 1) -> CopyWithCard {
        CopyWithCard(
            copy: fxCopy("s-\(localId)", language, quantity: quantity, createdAt: fxInstant("\(dayText)T12:00:00Z")),
            card: fxCard("s-\(localId)", "s", localId, language),
            set: set
        )
    }

    private func price(_ localId: String, _ minor: Int64) -> (String, [CachedPriceEntity]) {
        ("s-\(localId)", [CachedPriceEntity(cardId: "s-\(localId)", source: .cardmarket, variant: .normal, currency: "EUR",
                                            trend: minor, low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch)])
    }

    private func history(_ localId: String, _ points: (String, Int64)...) -> (String, [PriceHistoryEntity]) {
        let dated = points.map { (fxDay($0.0), Optional($0.1)) }
        let months = Dictionary(grouping: dated) { $0.0.yearMonth }
        return ("s-\(localId)", months.keys.sorted().map { m in
            PriceHistoryCodec.entity(cardId: "s-\(localId)", source: .cardmarket, variant: .normal, month: m, points: months[m]!)
        })
    }

    func testReadyRecapsLastMonthAlwaysLastYearInJanuary() {
        XCTAssertEqual(RecapPeriod.ready(fxDay("2026-12-03")), [november])
        XCTAssertEqual(RecapPeriod.ready(fxDay("2027-01-20")), [RecapPeriod.month(fxMonth(2026, 12)), RecapPeriod.year(2026)])
        XCTAssertEqual(november.key, "2026-11")
        XCTAssertEqual(RecapPeriod.year(2026).key, "2026")
    }

    func testCountsWhatWasAddedInThePeriodValueNowAndTheTopFind() {
        let copies = [copy("001", "2026-10-30"), copy("002", "2026-11-02", quantity: 2), copy("003", "2026-11-30"), copy("003", "2026-12-01")]
        let prices = Dictionary(uniqueKeysWithValues: [price("001", 100), price("002", 250), price("003", 900)])

        let recap = Recaps.build(november, copies: copies, pricesByCard: prices, source: .cardmarket, history: nil, zone: utc)

        XCTAssertEqual(recap.cardsAdded, 3)
        XCTAssertEqual(recap.valueAdded.amountMinor, 2 * 250 + 900)
        XCTAssertEqual(recap.topFind?.card.localId, "003")
        // Without Pro there is no history, so no value change and no riser.
        XCTAssertNil(recap.valueChange)
        XCTAssertNil(recap.bestRiser)
        XCTAssertFalse(recap.isEmpty)
    }

    func testASetCompletedInThePeriodIsListedPerLanguage() {
        let copies = [copy("001", "2026-10-02"), copy("002", "2026-10-05"), copy("003", "2026-11-12"), copy("001", "2026-11-13", language: "de")]

        let recap = Recaps.build(november, copies: copies, pricesByCard: [:], source: .cardmarket, history: nil, zone: utc)

        XCTAssertEqual(recap.setsCompleted, [RecapSet(name: "151", language: "en")])
        XCTAssertEqual(Recaps.completionDate(copies.filter { $0.copy.cardLanguage == "en" }, printedTotal: 3, zone: utc), fxDay("2026-11-12"))
        XCTAssertTrue(Recaps.build(.month(fxMonth(2026, 10)), copies: copies, pricesByCard: [:], source: .cardmarket, history: nil, zone: utc)
            .setsCompleted.isEmpty)
    }

    func testWithProHistoryValueChangeCountsCopiesOwnedThenAndFindsTheBestRiser() {
        let copies = [copy("001", "2026-10-01"), copy("002", "2026-10-01"), copy("003", "2026-11-20")]
        let history = Dictionary(uniqueKeysWithValues: [
            self.history("001", ("2026-10-31", 100), ("2026-11-01", 110), ("2026-11-30", 160)),
            self.history("002", ("2026-11-01", 500), ("2026-11-30", 450)),
            self.history("003", ("2026-11-01", 300), ("2026-11-30", 320)),
        ])

        let recap = Recaps.build(november, copies: copies, pricesByCard: [:], source: .cardmarket, history: history, zone: utc)

        // 1 Nov: 001 and 002 owned (110 + 500); 30 Nov: all three (160 + 450 + 320).
        XCTAssertEqual(recap.valueChange, RecapValueChange(startMinor: 610, endMinor: 930, currency: "EUR"))
        // 001 rose by 50, 003 by 20 (owned by the end), 002 fell.
        XCTAssertEqual(recap.bestRiser?.card.localId, "001")
        XCTAssertEqual(recap.bestRiser?.deltaMinor, 50)
    }

    func testThePeriodFollowsTheZone() {
        // 23:30 UTC on 31 Oct is already November in Berlin winter time.
        let late = fxInstant("2026-10-31T23:30:00Z")
        XCTAssertFalse(november.contains(late, zone: utc))
        XCTAssertTrue(november.contains(late, zone: TimeZone(secondsFromGMT: 3600)!))
    }
}
