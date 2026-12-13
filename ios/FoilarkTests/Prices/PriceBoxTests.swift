// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `PercentChangeTest`, `PriceLoadTest` and the rules of `PriceBox` (`PriceViews.kt`).
final class PriceBoxTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    private let utc = TimeZone(identifier: "UTC")!
    private let day = LocalDate(year: 2026, month: 11, day: 17)!

    private func price(
        _ source: PriceSource, _ variant: PriceVariant, _ trend: Int64?, date: LocalDate? = nil, productId: Int64? = nil
    ) -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: "sv03.5-003", source: source, variant: variant, currency: source.currency, trend: trend, low: nil, avg: nil,
            priceDate: (date ?? day).startOfDayUTC, fetchedAt: day.startOfDayUTC, productId: productId
        )
    }

    private func content(
        _ prices: [CachedPriceEntity], primary: PriceSource, finish: Finish = .holo, language: String = "en", load: PriceLoad = .done
    ) -> PriceBoxContent {
        PriceBoxContent(
            prices: prices, primary: primary, finish: finish, edition: .unlimited, cardLanguage: language, load: load,
            now: day.startOfDayUTC.plus(hours: 12), zone: utc, locale: en
        )
    }

    // MARK: PercentChangeTest

    func testAChangeThatRoundsToZeroPercentHasNoPercentage() {
        // 684,00 € to 684,20 €: +0.03 %, which would read "+0 %" next to an up arrow (#173).
        XCTAssertNil(PriceLabels.percentChange(from: 68_400, to: 68_420))
        XCTAssertNil(PriceLabels.percentChange(from: 100, to: 100))
        XCTAssertNil(PriceLabels.percentChange(from: 0, to: 50))
        XCTAssertNotNil(PriceLabels.percentChange(from: 1_000, to: 1_001))
        XCTAssertNotNil(PriceLabels.percentChange(from: 100, to: 112))
    }

    func testPercentagesUseOneDecimalBelowTenPercent() {
        XCTAssertEqual(PriceLabels.percentChange(from: 100, to: 112, locale: en), "12%")
        XCTAssertEqual(PriceLabels.percentChange(from: 1_000, to: 1_045, locale: en), "4.5%")
        XCTAssertEqual(PriceLabels.percentChange(from: 200, to: 150, locale: en), "25%")
    }

    // MARK: PriceLoadTest

    func testRefreshResultMapsToTheLoadState() {
        XCTAssertEqual(PriceLoad(.updated(cards: 0)), .done)
        XCTAssertEqual(PriceLoad(.failed(cards: 0, reason: "offline")), .failed)
    }

    func testFailedRefreshWithoutACachedPriceIsAnErrorAndNotNoPrice() {
        XCTAssertEqual(NoPrice.of([], load: .failed), .failed)
        XCTAssertEqual(NoPrice.of([], load: .loading), .loading)
        XCTAssertEqual(NoPrice.of([], load: .done), .none)
    }

    func testCachedPricesForOtherPrintingsMeanNoPriceForThisOneWhateverTheRefreshDid() {
        let cached = price(.cardmarket, .holo, 120)
        for load in PriceLoad.allCases { XCTAssertEqual(NoPrice.of([cached], load: load), .none) }
    }

    // MARK: Main and secondary price

    func testTheMainMarketLeadsAndTheOtherFollowsSmaller() {
        let box = content([price(.cardmarket, .normal, 279), price(.tcgplayer, .holo, 96)], primary: .tcgplayer)
        guard case let .quotes(first, second, _) = box.body else { return XCTFail("no quotes: \(box.body)") }
        XCTAssertEqual(first.source, .tcgplayer)
        XCTAssertEqual(first.amountMinor, 96)
        XCTAssertEqual(second?.source, .cardmarket)
        XCTAssertEqual(PriceLabels.quote(first), ["TCGplayer market", "Holo"])
        // Cardmarket's guide mixes languages and its plain trend covers all printings.
        XCTAssertEqual(PriceLabels.quote(second!), ["Cardmarket trend, all languages", "All printings"])
    }

    func testAPrintTcgplayerDoesNotPriceGetsCardmarketAloneEvenWithTcgplayerAsMain() {
        let box = content([price(.cardmarket, .normal, 279), price(.tcgplayer, .holo, 96)], primary: .tcgplayer, language: "de")
        guard case let .quotes(first, second, _) = box.body else { return XCTFail("no quotes") }
        XCTAssertEqual(first.source, .cardmarket)
        XCTAssertNil(second)
    }

    func testWithoutAMainPriceTheSecondaryOneLeadsAlone() {
        let box = content([price(.cardmarket, .normal, 279)], primary: .tcgplayer)
        guard case let .quotes(first, second, _) = box.body else { return XCTFail("no quotes") }
        XCTAssertEqual(first.source, .cardmarket)
        XCTAssertNil(second)
    }

    func testNoPriceSaysWhy() {
        XCTAssertEqual(content([], primary: .cardmarket, load: .loading).body, .noPrice(.loading))
        XCTAssertEqual(content([], primary: .cardmarket, load: .failed).body, .noPrice(.failed))
        // A first-edition-only price never stands in for an unlimited copy.
        XCTAssertEqual(content([price(.tcgplayer, .firstEdition, 500)], primary: .tcgplayer, finish: .normal).body, .noPrice(.none))
    }

    // MARK: Notes

    func testOneDateForBothMarketsOnTheSameDay() {
        let box = content([price(.cardmarket, .normal, 279), price(.tcgplayer, .holo, 96)], primary: .tcgplayer)
        guard case let .quotes(_, _, notes) = box.body else { return XCTFail("no quotes") }
        XCTAssertEqual(notes, [
            "Prices from Nov 17, 2026",
            "Not adjusted for condition or grade.",
            "Each market's price is in its own currency. Prices are never converted.",
        ])
    }

    func testEachMarketNamesItsOwnDateAndAnOldPriceIsCalledOut() {
        let old = day.minus(days: 5)
        let box = content([price(.cardmarket, .normal, 279, date: old), price(.tcgplayer, .holo, 96)], primary: .tcgplayer)
        guard case let .quotes(_, _, notes) = box.body else { return XCTFail("no quotes") }
        XCTAssertEqual(notes[0], "TCGplayer prices from Nov\u{00A0}17,\u{00A0}2026\nCardmarket prices from Nov\u{00A0}12,\u{00A0}2026")
        XCTAssertEqual(notes.last, "The Cardmarket price is from Nov 12, 2026 and may be out of date.")
    }

    // MARK: Links

    func testLinksFollowThePriceOrderAndCardmarketFiltersTheCardLanguage() {
        let prices = [price(.cardmarket, .normal, 279, productId: 739_322), price(.tcgplayer, .holo, 96, productId: 517_045)]
        let tcgplayerFirst = content(prices, primary: .tcgplayer)
        XCTAssertEqual(tcgplayerFirst.links.map(\.source), [.tcgplayer, .cardmarket])
        XCTAssertEqual(tcgplayerFirst.links[0].url, "https://www.tcgplayer.com/product/517045")
        XCTAssertEqual(tcgplayerFirst.links[0].label, "Open on TCGplayer")
        XCTAssertEqual(tcgplayerFirst.links[1].url, "https://www.cardmarket.com/en/Pokemon/Products?idProduct=739322&language=1")
        XCTAssertEqual(tcgplayerFirst.links[1].label, "Open on Cardmarket (English\u{00A0}offers)")

        let german = content(prices, primary: .tcgplayer, language: "de")
        XCTAssertEqual(german.links.map(\.source), [.cardmarket, .tcgplayer])
        XCTAssertEqual(german.links[0].url, "https://www.cardmarket.com/en/Pokemon/Products?idProduct=739322&language=3")
    }

    func testALanguageCardmarketDoesNotFilterGetsThePlainLink() {
        let box = content([price(.cardmarket, .normal, 279, productId: 1)], primary: .cardmarket, language: "id")
        XCTAssertEqual(box.links.map(\.label), ["Open on Cardmarket"])
        XCTAssertEqual(box.links[0].url, "https://www.cardmarket.com/en/Pokemon/Products?idProduct=1")
    }
}
