// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// History rows of one card and printing, split by month like the cache.
func fxHistoryRows(_ cardId: String, _ source: PriceSource, _ variant: PriceVariant, _ points: [(String, Int64?)]) -> [PriceHistoryEntity] {
    let dated = points.map { (fxDay($0.0), $0.1) }
    var months: [YearMonth] = []
    var byMonth: [YearMonth: [(LocalDate, Int64?)]] = [:]
    for point in dated {
        if byMonth[point.0.yearMonth] == nil { months.append(point.0.yearMonth) }
        byMonth[point.0.yearMonth, default: []].append(point)
    }
    return months.map { PriceHistoryCodec.entity(cardId: cardId, source: source, variant: variant, month: $0, points: byMonth[$0]!) }
}

/// Port of the pure tests of android `data/prices/PriceHistoryTest.kt`. The repository and HTTP tests are Wave B's.
final class PriceHistoryTests: XCTestCase {
    private func row(_ cardId: String, _ source: PriceSource, _ variant: PriceVariant, _ points: (String, Int64?)...) -> PriceHistoryEntity {
        let dated = points.map { (fxDay($0.0), $0.1) }
        return PriceHistoryCodec.entity(cardId: cardId, source: source, variant: variant, month: dated[0].0.yearMonth, points: dated)
    }

    func testShardsMatchTheBackendsShardOf() {
        // The cases of backend/importer/test/import.test.ts ("shards card IDs by set"), plus a few more.
        XCTAssertEqual(PriceShards.of("sv03.5-025"), "sv03.5")
        XCTAssertEqual(PriceShards.of("SV2a-025"), "SV2a")
        XCTAssertEqual(PriceShards.of("swsh12pt5gg-GG01"), "swsh12pt5gg")
        XCTAssertEqual(PriceShards.of("nodash"), "_misc")
        XCTAssertEqual(PriceShards.of("..-1"), "_misc")
        XCTAssertEqual(PriceShards.of("swsh12.5-GG-01"), "swsh12.5-GG")
        XCTAssertEqual(PriceShards.of("-025"), "_misc")
        XCTAssertEqual(PriceShards.of(".x-025"), "_misc")
    }

    func testCodecPacksAMonthAndSkipsGapsAndMalformedRows() {
        let packed = row("a-1", .cardmarket, .normal, ("2026-11-17", 120), ("2026-11-18", nil), ("2026-11-19", 125))
        XCTAssertEqual(packed.month, "2026-11")
        XCTAssertEqual(packed.days, "17,18,19")
        XCTAssertEqual(packed.amounts, "120,,125")
        XCTAssertEqual(PriceHistoryCodec.points(packed), [PricePoint(date: fxDay("2026-11-17"), amountMinor: 120), PricePoint(date: fxDay("2026-11-19"), amountMinor: 125)])
        var badAmounts = packed
        badAmounts.amounts = "1,2"
        XCTAssertEqual(PriceHistoryCodec.points(badAmounts), [])
        var badMonth = packed
        badMonth.month = "nope"
        XCTAssertEqual(PriceHistoryCodec.points(badMonth), [])
        var badDays = packed
        badDays.days = "17,31,40"
        XCTAssertEqual(PriceHistoryCodec.points(badDays), [PricePoint(date: fxDay("2026-11-17"), amountMinor: 120)])
    }

    func testJsonMapsTheBackendFormatToRowsPerPrinting() throws {
        // The example from backend/README.md ("Price history"), plus a set without a file and odd TCGplayer printings.
        let envelope = """
            {"month":"2026-11","sets":{
              "sv03.5":{"version":1,"set":"sv03.5","month":"2026-11","generatedAt":"2026-11-18T04:40:00.000Z",
                "days":["2026-11-17","2026-11-18"],
                "cards":{"sv03.5-025":{"cardmarket":{"normal":[120,125],"holo":[240,null]},
                                       "tcgplayer":{"Normal":[80,82],"Cosmos Holofoil":[5,5],"Unlimited":[1,1]}}}},
              "sv08":null}}
            """
        let months = try PriceHistoryJSON.parseEnvelope(envelope)
        XCTAssertEqual(Set(months.keys), ["sv03.5"])
        let rows = Dictionary(uniqueKeysWithValues: months["sv03.5"]!.cards["sv03.5-025"]!.map { ("\($0.source.rawValue)/\($0.variant.rawValue)", $0) })
        // Holo is Cardmarket's foil price, stored as reverse holo; "Unlimited" is a second NORMAL and dropped.
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows["CARDMARKET/NORMAL"]?.days, "17,18")
        XCTAssertEqual(rows["CARDMARKET/NORMAL"]?.amounts, "120,125")
        XCTAssertEqual(rows["CARDMARKET/REVERSE_HOLO"]?.amounts, "240,")
        XCTAssertEqual(rows["TCGPLAYER/NORMAL"]?.amounts, "80,82")
        // A cut-off answer is an error, not an empty month (android `httpApi_…CutOffAnswers`).
        XCTAssertThrowsError(try PriceHistoryJSON.parseEnvelope(#"{"month":"2026-11","sets":{"sv03.5":{"version":1,"#))
        XCTAssertEqual(try PriceHistoryJSON.parseEnvelope(#"{"month":"2026-11","sets":{"sv03.5":null,"SV2a":null}}"#), [:])
    }

    func testSeriesUsesThePriceVariantCandidatesOnePrintingPerSeries() {
        let rows = [
            row("c-1", .tcgplayer, .holo, ("2026-11-17", 500), ("2026-11-18", nil), ("2026-11-19", 520)),
            row("c-1", .tcgplayer, .normal, ("2026-11-17", 100), ("2026-11-18", 110), ("2026-11-19", 105)),
            row("c-1", .tcgplayer, .reverseHolo, ("2026-11-17", 300)),
            row("c-1", .cardmarket, .normal, ("2026-11-17", 999)),
        ]
        // A holo copy on TCGplayer: the holo series, with a gap where the market had no holo price.
        XCTAssertEqual(PriceHistorySelection.series(rows, source: .tcgplayer, finish: .holo, edition: .unlimited),
                       [PricePoint(date: fxDay("2026-11-17"), amountMinor: 500), PricePoint(date: fxDay("2026-11-19"), amountMinor: 520)])
        // The fallback printing only when the preferred one has no price at all.
        XCTAssertEqual(PriceHistorySelection.series(rows.filter { $0.variant != .holo }, source: .tcgplayer, finish: .holo, edition: .unlimited),
                       [PricePoint(date: fxDay("2026-11-17"), amountMinor: 100), PricePoint(date: fxDay("2026-11-18"), amountMinor: 110),
                        PricePoint(date: fxDay("2026-11-19"), amountMinor: 105)])
        // Cardmarket doesn't split editions, so a 1st-edition copy has no Cardmarket history.
        XCTAssertEqual(PriceHistorySelection.series(rows, source: .cardmarket, finish: .normal, edition: .firstEdition), [])
    }

    func testPortfolioValuesTodaysCopiesCarryingPricesOverGaps() {
        let history: [String: [PriceHistoryEntity]] = [
            "a-1": [
                row("a-1", .cardmarket, .normal, ("2026-10-31", 100)),
                row("a-1", .cardmarket, .normal, ("2026-11-01", nil), ("2026-11-02", 120), ("2026-11-03", 130)),
            ],
            "b-1": [row("b-1", .cardmarket, .reverseHolo, ("2026-11-02", 50))],
        ]
        let copies = [fxCopy("a-1", quantity: 2), fxCopy("b-1", "de", finish: .reverseHolo), fxCopy("c-1")]

        let points = PriceHistorySelection.portfolio(copies, historyByCard: history, source: .cardmarket, from: fxDay("2026-11-01"))

        XCTAssertEqual(points, [
            PortfolioPoint(date: fxDay("2026-11-02"), valueMinor: 2 * 120 + 50, pricedCopies: 3),
            PortfolioPoint(date: fxDay("2026-11-03"), valueMinor: 2 * 130 + 50, pricedCopies: 3),
        ])
        // TCGplayer prices only English copies, as in PriceSelection.total.
        let tcgplayer = ["b-1": [row("b-1", .tcgplayer, .reverseHolo, ("2026-11-02", 70))]]
        XCTAssertEqual(PriceHistorySelection.portfolio(copies, historyByCard: tcgplayer, source: .tcgplayer, from: fxDay("2026-11-01")), [])
    }

    func testPortfolioCountsACopyAsUnpricedBeforeItsFirstPrice() {
        let history: [String: [PriceHistoryEntity]] = [
            "a-1": [row("a-1", .cardmarket, .normal, ("2026-11-01", 100), ("2026-11-02", 100))],
            "b-1": [row("b-1", .cardmarket, .normal, ("2026-11-02", 40))],
        ]
        let points = PriceHistorySelection.portfolio([fxCopy("a-1"), fxCopy("b-1")], historyByCard: history, source: .cardmarket, from: fxDay("2026-11-01"))
        XCTAssertEqual(points, [PortfolioPoint(date: fxDay("2026-11-01"), valueMinor: 100, pricedCopies: 1),
                                PortfolioPoint(date: fxDay("2026-11-02"), valueMinor: 140, pricedCopies: 2)])
    }

    func testFinalMonthsEndAfterTheBackendsRebuildWindow() {
        XCTAssertFalse(PriceHistorySelection.isFinal(fxMonth(2026, 11), fetchedAt: fxInstant("2026-12-07T23:59:00Z")))
        XCTAssertTrue(PriceHistorySelection.isFinal(fxMonth(2026, 11), fetchedAt: fxInstant("2026-12-08T00:00:00Z")))
        XCTAssertEqual(HistoryRange.quarter.from(fxDay("2026-11-19")), fxDay("2026-08-21"))
    }
}
