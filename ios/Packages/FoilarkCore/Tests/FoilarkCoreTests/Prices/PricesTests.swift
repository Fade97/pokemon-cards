// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

/// Port of android `data/prices/PricesTest.kt` (parsing, selection, regions, links), `PriceFreshnessTest.kt`,
/// `PriceBatchesTest.kt` and the threshold half of `ui/scan/HitRevealTest.kt`. The repository and HTTP tests are
/// Wave B's (`PriceRepository`).
final class PricesTests: XCTestCase {
    private let fetchedAt = fxInstant("2026-11-17T08:00:00Z")

    /// The card price example from backend/README.md, plus a 1st-edition TCGplayer price.
    private let example = """
        {
          "id": "sv03.5-025",
          "cardmarket": {
            "productId": 712345, "currency": "EUR", "mixedLanguages": true, "priceDate": "2026-11-16T02:00:00Z",
            "normal": { "low": 0.5, "trend": 1.2, "avg": 1.1, "avg1": 1.0, "avg7": 1.15, "avg30": 1.3 },
            "holo": { "low": 1.5, "trend": 2.4, "avg": 2.2, "avg1": 2.0, "avg7": 2.3, "avg30": 2.5 }
          },
          "tcgplayer": {
            "productId": 501234, "currency": "USD", "priceDate": "2026-11-15T20:00:00Z",
            "variants": {
              "Normal": { "low": 0.4, "mid": 0.9, "high": 5.0, "market": 0.8, "directLow": null },
              "1st Edition Holofoil": { "low": 40, "mid": 50, "high": 90, "market": 55.5, "directLow": null },
              "Cosmos Holofoil": { "low": 3, "mid": 4, "high": 5, "market": 4.2, "directLow": null }
            }
          }
        }
        """

    private func object(_ json: String) -> JSONObject { try! JSONValue.parse(json).objectValue! }

    private func rows() -> [CachedPriceEntity] { PriceJSON.parseCard(id: "sv03.5-025", card: object(example), fetchedAt: fetchedAt) }

    private func byKey(_ rows: [CachedPriceEntity]) -> [String: CachedPriceEntity] {
        Dictionary(uniqueKeysWithValues: rows.map { ("\($0.source.rawValue)/\($0.variant.rawValue)", $0) })
    }

    func testParseMapsMarketsAndPrintingsToCacheRows() {
        let rows = byKey(rows())
        XCTAssertEqual(rows.count, 4) // Cosmos Holofoil has no PriceVariant and is left out
        let cmNormal = rows["CARDMARKET/NORMAL"]!
        XCTAssertEqual(cmNormal.trend, 120)
        XCTAssertEqual(cmNormal.low, 50)
        XCTAssertEqual(cmNormal.productId, 712_345)
        XCTAssertEqual(cmNormal.priceDate, fxInstant("2026-11-16T02:00:00Z"))
        XCTAssertEqual(rows["CARDMARKET/REVERSE_HOLO"]?.trend, 240)

        let tcgNormal = rows["TCGPLAYER/NORMAL"]!
        XCTAssertEqual(tcgNormal.trend, 80) // TCGplayer market price is the headline
        XCTAssertEqual(tcgNormal.avg, 90) // mid
        XCTAssertEqual(tcgNormal.currency, "USD")
        XCTAssertEqual(rows["TCGPLAYER/FIRST_EDITION_HOLO"]?.trend, 5550)
    }

    func testParseReadsTheWeekAgoPricesPerPrinting() {
        // #186: the free files' `weekAgo`, keyed like the history files. Printings without one keep nil.
        var card = object(example)
        var cm = card.object("cardmarket")!
        cm.put("weekAgo", .object(object(#"{"date":"2026-11-09","prices":{"normal":1.0,"holo":0}}"#)))
        card.put("cardmarket", .object(cm))
        var tcg = card.object("tcgplayer")!
        tcg.put("weekAgo", .object(object(#"{"date":"2026-11-09","prices":{"Normal":0.75,"1st Edition Holofoil":60}}"#)))
        card.put("tcgplayer", .object(tcg))
        let rows = byKey(PriceJSON.parseCard(id: "sv03.5-025", card: card, fetchedAt: fetchedAt))

        XCTAssertEqual(rows["CARDMARKET/NORMAL"]?.weekAgoMinor, 100)
        XCTAssertEqual(rows["CARDMARKET/NORMAL"]?.weekAgoDate, fxDay("2026-11-09"))
        // A 0 is no price, as for the current prices.
        XCTAssertNil(rows["CARDMARKET/REVERSE_HOLO"]?.weekAgoMinor)
        XCTAssertNil(rows["CARDMARKET/REVERSE_HOLO"]?.weekAgoDate)
        XCTAssertEqual(rows["TCGPLAYER/NORMAL"]?.weekAgoMinor, 75)
        XCTAssertEqual(rows["TCGPLAYER/FIRST_EDITION_HOLO"]?.weekAgoMinor, 6000)
    }

    func testParseFilesWithoutWeekAgoStillParse() {
        let old = rows()
        XCTAssertTrue(old.allSatisfy { $0.weekAgoMinor == nil && $0.weekAgoDate == nil })
        var card = object(example)
        var cm = card.object("cardmarket")!
        cm.put("weekAgo", .object(object(#"{"date":"soon","prices":{"normal":1.0}}"#)))
        card.put("cardmarket", .object(cm))
        XCTAssertEqual(PriceJSON.parseCard(id: "sv03.5-025", card: card, fetchedAt: fetchedAt), old)
    }

    func testParseKeepsTheProductIdOfAMarketWithoutPrices() {
        let rows = PriceJSON.parseCard(
            id: "x", card: object(#"{"id":"x","cardmarket":{"productId":9,"priceDate":null,"normal":null,"holo":null},"tcgplayer":null}"#),
            fetchedAt: fetchedAt
        )
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].productId, 9)
        XCTAssertNil(rows[0].trend)
    }

    func testParseBatchAndTheRequestBody() throws {
        // From android `PriceRepositoryTest.httpApi_postsIds_andMaps429`.
        let json = #"{"prices":{"sv03.5-025":{"id":"sv03.5-025","cardmarket":null,"tcgplayer":{"productId":5,"currency":"USD","priceDate":null,"variants":{"Holofoil":{"low":1,"mid":2,"high":3,"market":2.5,"directLow":null}}}}},"missing":["nope"]}"#
        let batch = try PriceJSON.parseBatch(json, fetchedAt: fetchedAt)
        XCTAssertEqual(batch.missing, ["nope"])
        let row = batch.prices["sv03.5-025"]!.first!
        XCTAssertEqual(row.variant, .holo)
        XCTAssertEqual(row.trend, 250)
        XCTAssertEqual(PriceJSON.requestBody(ids: ["sv03.5-025", "nope"]), #"{"ids":["sv03.5-025","nope"]}"#)
        XCTAssertThrowsError(try PriceJSON.parseBatch(#"{"prices":{"sv03.5":{"#, fetchedAt: fetchedAt))
    }

    func testSelectionFollowsPriceVariantCandidates() {
        let prices = rows()
        XCTAssertEqual(PriceSelection.quote(prices, source: .cardmarket, finish: .holo, edition: .unlimited)?.amountMinor, 120)
        XCTAssertEqual(PriceSelection.quote(prices, source: .cardmarket, finish: .reverseHolo, edition: .unlimited)?.amountMinor, 240)
        // The guide doesn't split editions: no Cardmarket price rather than the unlimited one.
        XCTAssertNil(PriceSelection.quote(prices, source: .cardmarket, finish: .holo, edition: .firstEdition))
        // TCGplayer falls back from HOLO to NORMAL, and prices 1st edition separately.
        XCTAssertEqual(PriceSelection.quote(prices, source: .tcgplayer, finish: .holo, edition: .unlimited)?.amountMinor, 80)
        XCTAssertEqual(PriceSelection.quote(prices, source: .tcgplayer, finish: .holo, edition: .firstEdition)?.amountMinor, 5550)
        XCTAssertNil(PriceSelection.quote(prices, source: .tcgplayer, finish: .reverseHolo, edition: .unlimited))

        let (main, secondary) = PriceSelection.pair(prices, primary: .tcgplayer, finish: .normal, edition: .unlimited, cardLanguage: "en")
        XCTAssertEqual(main?.source, .tcgplayer)
        XCTAssertEqual(main?.currency, "USD")
        XCTAssertEqual(secondary?.source, .cardmarket)
        XCTAssertEqual(secondary?.mixesLanguages, true)
    }

    func testTotalMultipliesQuantitiesAndCountsUnpricedCopies() {
        let copies = [
            fxCopy("sv03.5-025", "de", quantity: 3, createdAt: fetchedAt),
            fxCopy("sv03.5-025", "en", finish: .reverseHolo, createdAt: fetchedAt),
            fxCopy("sv03.5-025", "en", quantity: 2, edition: .firstEdition, createdAt: fetchedAt),
            fxCopy("unknown", "en", createdAt: fetchedAt),
        ]
        let value = PriceSelection.total(copies, pricesByCard: ["sv03.5-025": rows()], source: .cardmarket)
        XCTAssertEqual(value.amountMinor, 3 * 120 + 240)
        XCTAssertEqual(value.currency, "EUR")
        XCTAssertEqual(value.unpricedCopies, 3)
        XCTAssertEqual(value.pricedCopies, 4)
        XCTAssertEqual(value.totalCopies, 7)
        XCTAssertEqual((value + .empty(.cardmarket)), value)
    }

    func testTcgplayerPricesOnlyEnglishCopies() {
        let prices = rows()
        let de = fxCopy("sv03.5-025", "de", quantity: 2, createdAt: fetchedAt)
        let en = fxCopy("sv03.5-025", "en", createdAt: fetchedAt)

        // The German copy shares the TCGdex id, but the USD price is the English print's: not its value.
        XCTAssertNil(PriceSelection.quote(prices, source: .tcgplayer, copy: de))
        let total = PriceSelection.total([de, en], pricesByCard: ["sv03.5-025": prices], source: .tcgplayer)
        XCTAssertEqual(total.amountMinor, 80)
        XCTAssertEqual(total.unpricedCopies, 2)
        // In Cardmarket's (mixed-language) guide both count.
        XCTAssertEqual(PriceSelection.total([de, en], pricesByCard: ["sv03.5-025": prices], source: .cardmarket).amountMinor, 3 * 120)

        // Its own price in a list and on the card detail comes from Cardmarket, with no TCGplayer price next to it.
        XCTAssertEqual(PriceSelection.copyQuote(prices, primary: .tcgplayer, copy: de)?.source, .cardmarket)
        XCTAssertEqual(PriceSelection.copyQuote(prices, primary: .tcgplayer, copy: en)?.source, .tcgplayer)
        let (main, secondary) = PriceSelection.pair(prices, primary: .tcgplayer, finish: .normal, edition: .unlimited, cardLanguage: "de")
        XCTAssertEqual(main?.source, .cardmarket)
        XCTAssertEqual(main?.amountMinor, 120)
        XCTAssertNil(secondary)
        XCTAssertNil(PriceSelection.pair(prices, primary: .cardmarket, finish: .normal, edition: .unlimited, cardLanguage: "de").secondary)
    }

    func testTotalDateIsTheOldestPriceDate() {
        let prices = rows()
        let copies = [fxCopy("sv03.5-025", "en"), fxCopy("sv03.5-025", "en", finish: .reverseHolo)]
        XCTAssertEqual(PriceSelection.totalDate(copies, pricesByCard: ["sv03.5-025": prices], source: .cardmarket), fxInstant("2026-11-16T02:00:00Z"))
        XCTAssertNil(PriceSelection.totalDate([fxCopy("x")], pricesByCard: [:], source: .cardmarket))
    }

    func testRegionPicksTheMarketByCountry() {
        XCTAssertEqual(PriceRegion.defaultSource(locale: Locale(identifier: "de_DE")), .cardmarket)
        XCTAssertEqual(PriceRegion.defaultSource(locale: Locale(identifier: "fr_FR")), .cardmarket)
        XCTAssertEqual(PriceRegion.defaultSource(locale: Locale(identifier: "en_US")), .tcgplayer)
        XCTAssertEqual(PriceRegion.defaultSource(locale: Locale(identifier: "fr_CA")), .tcgplayer)
        XCTAssertEqual(PriceRegion.defaultSource(locale: Locale(identifier: "en")), .cardmarket) // no country
        XCTAssertEqual(PriceRegion.defaultSource(regionCode: "pr"), .tcgplayer)
        XCTAssertEqual(PriceRegion.effective(.tcgplayer, locale: Locale(identifier: "de_DE")), .tcgplayer)
        XCTAssertEqual(PriceRegion.effective(.auto, locale: Locale(identifier: "it_IT")), .cardmarket)
        XCTAssertEqual(PriceRegion.regionCode(of: Locale(identifier: "zh_Hant_TW")), "TW")
    }

    func testLinksFilterCardmarketByTheCardsLanguage() {
        XCTAssertEqual(MarketLinks.cardmarket(productId: 712_345, cardLanguage: "de", uiLocale: Locale(identifier: "de_DE")),
                       "https://www.cardmarket.com/de/Pokemon/Products?idProduct=712345&language=3")
        XCTAssertEqual(MarketLinks.cardmarket(productId: 1, cardLanguage: "ja", uiLocale: Locale(identifier: "ja_JP")),
                       "https://www.cardmarket.com/en/Pokemon/Products?idProduct=1&language=7")
        XCTAssertEqual(MarketLinks.cardmarket(productId: 1, cardLanguage: "nl", uiLocale: Locale(identifier: "en_US")),
                       "https://www.cardmarket.com/en/Pokemon/Products?idProduct=1")
        XCTAssertEqual(MarketLinks.tcgplayer(productId: 501_234), "https://www.tcgplayer.com/product/501234")
        XCTAssertTrue(MarketLinks.filtersLanguage("zh-TW"))
        XCTAssertFalse(MarketLinks.filtersLanguage("nl"))
    }

    func testImageUrls() {
        XCTAssertEqual(cardImageUrl("https://assets.tcgdex.net/en/sv/sv03.5/025/", quality: .low), "https://assets.tcgdex.net/en/sv/sv03.5/025/low.webp")
        XCTAssertEqual(cardImageUrl(" https://x ", quality: .high), "https://x/high.webp")
        XCTAssertNil(cardImageUrl("", quality: .low))
        XCTAssertNil(cardImageUrl(nil, quality: .low))
    }
}

/// Port of android `data/prices/PriceFreshnessTest.kt`.
final class PriceFreshnessTests: XCTestCase {
    private let now = fxInstant("2026-11-18T09:00:00Z")

    private func quote(_ source: PriceSource, priceDate: Instant?, fetchedAt: Instant? = nil) -> PriceQuote {
        PriceQuote(source: source, variant: .normal, amountMinor: 100, currency: source.currency, priceDate: priceDate, fetchedAt: fetchedAt ?? now)
    }

    func testEachMarketIsJudgedOnItsOwnPriceDateNotTheDownloadTime() {
        let cardmarket = PriceFreshness.of(quote(.cardmarket, priceDate: now.minus(days: 10)), now: now)
        let tcgplayer = PriceFreshness.of(quote(.tcgplayer, priceDate: now.minus(seconds: 20 * 3600)), now: now)
        XCTAssertTrue(cardmarket.stale)
        XCTAssertEqual(cardmarket.date, now.minus(days: 10))
        XCTAssertFalse(tcgplayer.stale)
        XCTAssertEqual(tcgplayer.source, .tcgplayer)
    }

    func testFreshMarketDateIsNotStaleEvenWhenTheDownloadIsOld() {
        XCTAssertFalse(PriceFreshness.of(quote(.cardmarket, priceDate: now.minus(days: 1), fetchedAt: now.minus(days: 30)), now: now).stale)
    }

    func testWithoutAMarketDateTheDownloadTimeStandsIn() {
        let old = now.minus(days: 4)
        let date = PriceFreshness.of(quote(.tcgplayer, priceDate: nil, fetchedAt: old), now: now)
        XCTAssertEqual(date.date, old)
        XCTAssertTrue(date.stale)
    }

    func testStaleOnlyAfterThreeDays() {
        XCTAssertFalse(PriceFreshness.of(quote(.cardmarket, priceDate: now.minus(seconds: PriceFreshness.staleAfterSeconds)), now: now).stale)
        XCTAssertTrue(PriceFreshness.of(quote(.cardmarket, priceDate: now.minus(seconds: PriceFreshness.staleAfterSeconds + 1)), now: now).stale)
    }
}

/// Port of android `data/prices/PriceBatchesTest.kt`.
final class PriceBatchesTests: XCTestCase {
    private func set(_ name: String, _ cards: Int) -> [String] {
        (1...cards).map { "\(name)-" + String(repeating: "0", count: max(0, 3 - String($0).count)) + String($0) }
    }

    func testCardsOfOneSetShareARequest() {
        let ids = set("sv01", 3) + set("base1", 2) + Array(set("sv01", 4).dropFirst(3))
        let batches = PriceBatches.of(ids.shuffled())
        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(Set(batches[0]), Set(ids))
    }

    func testARequestTouchesAtMostMaxSetsSets() {
        let ids = (1...10).flatMap { set("set\($0)", 2) }
        let batches = PriceBatches.of(ids, maxSets: 4)
        XCTAssertEqual(batches.count, 3)
        XCTAssertEqual(PriceBatches.of(ids).count, 5) // maxSets = 2
        for batch in batches { XCTAssertLessThanOrEqual(Set(batch.map(PriceShards.of)).count, 4) }
        XCTAssertEqual(Set(batches.joined()), Set(ids))
    }

    func testALargeSetIsSplitAtTheIdLimit() {
        let ids = set("sv03.5", 250) + set("sv04", 10)
        let batches = PriceBatches.of(ids)
        XCTAssertEqual(batches.map(\.count), [100, 100, 60])
        XCTAssertEqual(Set(batches.joined()), Set(ids))
    }

    func testNoIdsNoRequests() {
        XCTAssertEqual(PriceBatches.of([String]()), [])
    }

    func testBackendCardIdsAreChecked() {
        // From android `PriceRepositoryTest.refresh_skipsIdsTheBackendWouldReject_insteadOfFailingTheBatch`.
        XCTAssertTrue(PriceHistorySelection.isBackendCardId("sv03.5-025"))
        XCTAssertFalse(PriceHistorySelection.isBackendCardId("exu-?"))
        XCTAssertFalse(PriceHistorySelection.isBackendCardId(String(repeating: "x", count: 41)))
        XCTAssertFalse(PriceHistorySelection.isBackendCardId(""))
    }
}

/// The threshold half of android `ui/scan/HitRevealTest.kt` (#168).
final class HitRevealTests: XCTestCase {
    private func price(_ source: PriceSource, _ minor: Int64, variant: PriceVariant = .normal, currency: String? = nil) -> CachedPriceEntity {
        CachedPriceEntity(cardId: "c", source: source, variant: variant, currency: currency ?? source.currency, trend: minor,
                          low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch)
    }

    private func valuable(_ prices: [CachedPriceEntity], primary: PriceSource, language: String = "en", finish: Finish = .normal) -> Bool {
        HitReveal.isValuable(HitReveal.marketQuote(prices, source: primary, cardLanguage: language, finish: finish, edition: .unlimited), primary: primary)
    }

    func testThresholdIsTwentyInEachMarketsOwnCurrency() {
        XCTAssertEqual(HitReveal.threshold(.cardmarket), HitReveal.Threshold(amountMinor: 2000, currency: "EUR"))
        XCTAssertEqual(HitReveal.threshold(.tcgplayer), HitReveal.Threshold(amountMinor: 2000, currency: "USD"))
    }

    func testValuableFromTheThresholdUpInTheMainMarket() {
        XCTAssertFalse(valuable([price(.cardmarket, 1999)], primary: .cardmarket))
        XCTAssertTrue(valuable([price(.cardmarket, 2000)], primary: .cardmarket))
        XCTAssertTrue(valuable([price(.tcgplayer, 4500)], primary: .tcgplayer))
    }

    func testValuableNeverUsesTheOtherMarketsPrice() {
        // €60 on Cardmarket, nothing on TCGplayer: for a TCGplayer user it is not valuable, not "€60 ≥ $20".
        XCTAssertFalse(valuable([price(.cardmarket, 6000)], primary: .tcgplayer))
        XCTAssertTrue(valuable([price(.cardmarket, 6000)], primary: .cardmarket))
        XCTAssertFalse(valuable([price(.tcgplayer, 6000)], primary: .cardmarket))
        // TCGplayer doesn't price a German print, so its English price never makes the German copy valuable.
        XCTAssertFalse(valuable([price(.tcgplayer, 6000)], primary: .tcgplayer, language: "de"))
        // A price stored in an unexpected currency is not compared with the threshold either.
        XCTAssertFalse(valuable([price(.tcgplayer, 6000, currency: "EUR")], primary: .tcgplayer))
    }

    func testValuableFollowsTheCopysFinishAndNeedsAPrice() {
        let prices = [price(.cardmarket, 800), price(.cardmarket, 2500, variant: .reverseHolo)]
        XCTAssertFalse(valuable(prices, primary: .cardmarket))
        XCTAssertTrue(valuable(prices, primary: .cardmarket, finish: .reverseHolo))
        XCTAssertFalse(valuable([], primary: .cardmarket))
    }
}
