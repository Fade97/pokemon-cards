// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

/// Port of android `model/MoneyTest.kt`.
final class MoneyTests: XCTestCase {
    func testParseMinorAcceptsCommaAndDotDecimals() {
        XCTAssertEqual(Money.parseMinor("24,50"), 2450)
        XCTAssertEqual(Money.parseMinor("24.50"), 2450)
        XCTAssertEqual(Money.parseMinor("24.5"), 2450)
        XCTAssertEqual(Money.parseMinor("24"), 2400)
        XCTAssertEqual(Money.parseMinor("1.234,50"), 123_450)
        XCTAssertEqual(Money.parseMinor("1,234.50"), 123_450)
        XCTAssertEqual(Money.parseMinor("1,234"), 123_400)
        XCTAssertNil(Money.parseMinor(""))
        XCTAssertNil(Money.parseMinor("abc"))
        XCTAssertNil(Money.parseMinor("-3"))
        XCTAssertEqual(Money.parseMinor(" 1 234,5 "), 123_450)
    }

    func testFormatUsesTheLocaleAndCurrency() {
        let nbsp: (String) -> String = { $0.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(nbsp(Money.format(3890, currency: "EUR", locale: Locale(identifier: "de_DE"))), "38,90 €")
        XCTAssertEqual(Money.format(4410, currency: "USD", locale: Locale(identifier: "en_US")), "$44.10")
        XCTAssertEqual(Money.formatPlain(2450, locale: Locale(identifier: "de_DE")), "24,50")
    }

    func testFormatWholeHasNoCents() {
        // From android `ui/scan/HitRevealTest.threshold_isTwentyInEachMarketsOwnCurrency`.
        XCTAssertEqual(Money.formatWhole(2000, currency: "EUR", locale: Locale(identifier: "en_US")), "€20")
        XCTAssertEqual(Money.formatWhole(2000, currency: "USD", locale: Locale(identifier: "en_US")), "$20")
    }

    func testToMinorRoundsHalfUp() {
        XCTAssertEqual(Money.toMinor(1.2), 120)
        XCTAssertEqual(Money.toMinor(1.005), 101)
        XCTAssertEqual(Money.toMinor(55.5), 5550)
        XCTAssertEqual(Money.toMinor(0.004), 0)
    }

    func testPlainStringIsTheCsvPrice() {
        XCTAssertEqual(Money.plainString(2450), "24.50")
        XCTAssertEqual(Money.plainString(5), "0.05")
        XCTAssertEqual(Money.plainString(123_400), "1234.00")
    }

    func testLocalCurrencyFallsBackToEuro() {
        XCTAssertEqual(Money.localCurrency(locale: Locale(identifier: "en_US")), "USD")
        XCTAssertEqual(Money.localCurrency(locale: Locale(identifier: "de_DE")), "EUR")
    }
}

/// Port of android `model/PriceVariantTest.kt`.
final class PriceVariantTests: XCTestCase {
    func testTcgplayerSubTypes() {
        XCTAssertEqual(PriceVariant.fromTcgplayerSubType("Normal"), .normal)
        XCTAssertEqual(PriceVariant.fromTcgplayerSubType("Unlimited"), .normal)
        XCTAssertEqual(PriceVariant.fromTcgplayerSubType("Unlimited Holofoil"), .holo)
        XCTAssertEqual(PriceVariant.fromTcgplayerSubType("Reverse Holofoil"), .reverseHolo)
        XCTAssertEqual(PriceVariant.fromTcgplayerSubType("1st Edition Normal"), .firstEdition)
        XCTAssertEqual(PriceVariant.fromTcgplayerSubType("1st Edition Holofoil"), .firstEditionHolo)
        XCTAssertNil(PriceVariant.fromTcgplayerSubType("Something New"))
    }

    func testCardmarketPricesFoilAsReverseAndSkipsSpecialEditions() {
        XCTAssertEqual(PriceVariant.candidates(.cardmarket, .normal, .unlimited), [.normal])
        XCTAssertEqual(PriceVariant.candidates(.cardmarket, .holo, .unlimited), [.normal])
        XCTAssertEqual(PriceVariant.candidates(.cardmarket, .reverseHolo, .unlimited), [.reverseHolo])
        XCTAssertEqual(PriceVariant.candidates(.cardmarket, .holo, .firstEdition), [])
        XCTAssertEqual(PriceVariant.candidates(.cardmarket, .holo, .shadowless), [])
    }

    func testTcgplayerFirstEditionHoloIsItsOwnPrice() {
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .holo, .firstEdition), [.firstEditionHolo])
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .holo, .unlimited), [.holo, .normal])
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .normal, .unlimited), [.normal, .holo])
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .reverseHolo, .unlimited), [.reverseHolo])
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .normal, .shadowless), [])
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .reverseHolo, .firstEdition), [])
        XCTAssertEqual(PriceVariant.candidates(.tcgplayer, .other, .firstEdition), [.firstEdition, .firstEditionHolo])
    }
}

/// Port of android `model/PrintingsTest.kt` and `VariantCheckTest.kt`.
final class PrintingsTests: XCTestCase {
    private func printings(_ keys: String...) -> Printings? { Printings.ofKeys(keys) }

    func testOnlyFinishNeedsExactlyOneFinish() {
        XCTAssertEqual(printings("holo")?.onlyFinish, .holo)
        XCTAssertEqual(printings("reverse")?.onlyFinish, .reverseHolo)
        XCTAssertEqual(printings("normal", "firstEdition")?.onlyFinish, .normal)
        XCTAssertEqual(printings("holo", "firstEdition", "wPromo")?.onlyFinish, .holo)
        XCTAssertNil(printings("normal", "reverse")?.onlyFinish)
        XCTAssertNil(printings("firstEdition")?.onlyFinish)
    }

    func testNoKnownKeyIsUnknown() {
        XCTAssertNil(Printings.ofKeys([String]()))
        XCTAssertNil(printings("galaxy"))
        XCTAssertNil(Printings.parse(nil))
        XCTAssertNil(Printings.parse(""))
    }

    func testStoredFormRoundTripsInPackOrder() throws {
        let p = printings("firstEdition", "holo")
        XCTAssertEqual(p?.description, "holo,firstEdition")
        XCTAssertEqual(Printings.parse("holo,firstEdition"), p)
        // The Room converter's job: Codable as the same text.
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "\"holo,firstEdition\"")
        XCTAssertEqual(try JSONDecoder().decode(Printings.self, from: data), p)
    }

    func testABaseSetCardAsksForTheEditionOnlyWithA1stEditionPrinting() {
        XCTAssertTrue(needsVariantCheck(setId: "base1", printings: printings("holo", "firstEdition")))
        XCTAssertFalse(needsVariantCheck(setId: "base1", printings: printings("holo")))
    }

    func testACardOutsideTheWotcSetsWithA1stEditionPrintingAsksToo() {
        XCTAssertTrue(needsVariantCheck(setId: "neo1-jp", printings: printings("normal", "firstEdition")))
        XCTAssertFalse(needsVariantCheck(setId: "sv03.5", printings: printings("normal", "reverse")))
    }

    func testUnknownPrintingsFallBackToTheSetList() {
        XCTAssertTrue(needsVariantCheck(setId: "base1", printings: nil))
        XCTAssertTrue(needsVariantCheck(setId: "Neo4", printings: nil))
        XCTAssertFalse(needsVariantCheck(setId: "base4", printings: nil))
        XCTAssertFalse(needsVariantCheck(setId: "sv03.5", printings: nil))
    }

    func testPrintedFinishesComeFirstAndTheOthersStaySelectable() {
        XCTAssertEqual(finishOrder(printings("holo", "firstEdition")), [.holo, .normal, .reverseHolo, .other])
        XCTAssertEqual(finishOrder(printings("reverse", "holo")), [.holo, .reverseHolo, .normal, .other])
        XCTAssertEqual(finishOrder(printings("normal", "reverse")), [.normal, .reverseHolo, .holo, .other])
        XCTAssertEqual(finishOrder(nil), Finish.allCases)
        XCTAssertEqual(finishOrder(printings("firstEdition")), Finish.allCases)
    }
}

/// The java.time counterparts and the entities' Codable form.
final class TimeAndCodableTests: XCTestCase {
    func testInstantTextIsJavasInstantToString() {
        XCTAssertEqual(Instant.epoch.description, "1970-01-01T00:00:00Z")
        XCTAssertEqual(fxInstant("2026-11-17T10:00:00Z").description, "2026-11-17T10:00:00Z")
        XCTAssertEqual(Instant(epochMilliseconds: 1_000_120).description, "1970-01-01T00:16:40.120Z")
        XCTAssertEqual(fxInstant("2026-11-18T04:40:00.000Z"), fxInstant("2026-11-18T04:40:00Z"))
        XCTAssertEqual(fxInstant("2026-11-18T06:40:00+02:00"), fxInstant("2026-11-18T04:40:00Z"))
        XCTAssertEqual(Instant(epochMilliseconds: -1).description, "1969-12-31T23:59:59.999Z")
        XCTAssertNil(Instant.parse("2026-11-18"))
        XCTAssertNil(Instant.parse("soon"))
        XCTAssertNil(Instant.parse("2026-02-30T00:00:00Z"))
    }

    func testLocalDateArithmeticAndText() {
        XCTAssertEqual(fxDay("2026-03-12").description, "2026-03-12")
        XCTAssertEqual(fxDay("2026-11-19").minus(days: 10), fxDay("2026-11-09"))
        XCTAssertEqual(fxDay("2024-02-28").plus(days: 1), fxDay("2024-02-29"))
        XCTAssertEqual(LocalDate(epochDay: 0), fxDay("1970-01-01"))
        XCTAssertEqual(fxDay("2000-03-01").epochDay, 11_017)
        XCTAssertNil(LocalDate.parse("2026-3-12"))
        XCTAssertEqual(fxMonth(2026, 11).plus(months: 2).description, "2027-01")
        XCTAssertEqual(fxMonth(2026, 1).minus(months: 1), fxMonth(2025, 12))
        XCTAssertEqual(fxMonth(2026, 2).lengthOfMonth, 28)
        XCTAssertEqual(fxInstant("2026-11-17T23:30:00Z").localDate(in: TimeZone(secondsFromGMT: 3600)!), fxDay("2026-11-18"))
    }

    func testEntitiesEncodeWithRoomColumnNamesAndKotlinEnumNames() throws {
        let price = CachedPriceEntity(cardId: "a", source: .tcgplayer, variant: .reverseHolo, currency: "USD", trend: 5, low: nil,
                                      avg: nil, priceDate: nil, fetchedAt: .epoch, weekAgoDate: fxDay("2026-11-09"))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(price)) as! [String: Any]
        XCTAssertEqual(json["trendMinor"] as? Int, 5)
        XCTAssertEqual(json["variant"] as? String, "REVERSE_HOLO")
        XCTAssertEqual(json["fetchedAt"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(json["weekAgoDate"] as? String, "2026-11-09")
        let copy = fxCopy("x-1", "de", finish: .reverseHolo)
        XCTAssertEqual(try JSONDecoder().decode(OwnedCopyEntity.self, from: JSONEncoder().encode(copy)), copy)
    }

    func testNumberKeysOfSearchAndCards() {
        // From android `CardSearchTest.cardsCarryTheirNumberKey`.
        XCTAssertEqual(fxCard("x-006", "x", "006", "en").numberKey, "6")
        XCTAssertEqual(fxCard("x-tg05", "x", "tg05", "en").numberKey, "TG05")
        XCTAssertEqual(fxCard("x-000", "x", "000", "en").numberKey, "")
    }

    func testUuidsAreLowerCaseLikeJava() {
        let uuid = newUUID()
        XCTAssertEqual(uuid, uuid.lowercased())
        XCTAssertNotEqual(uuid, newUUID())
        XCTAssertEqual(canonicalUUID("6F1C3C2E-6A43-4C39-9BB6-0F5F8A1E2B3C"), "6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c")
        XCTAssertNil(canonicalUUID("nope"))
    }
}
