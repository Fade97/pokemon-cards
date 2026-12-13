// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest
@testable import FoilarkCore

/// iOS-only: the bounds a backup's numbers must stay in, the slot cap and the overflow-safe aggregates (review d5a).
final class BackupBoundsTests: XCTestCase {
    private func json(sets: String = "[]", copies: String = "[]", alerts: String = "[]") -> String {
        """
        {"format":"cardindex-backup","version":3,"sets":\(sets),"cards":[],"collections":[],"copies":\(copies),
         "alerts":\(alerts),"wanted":[]}
        """
    }

    private func copy(quantity: String = "1", price: String? = nil) -> String {
        let pricePart = price.map { ",\"purchasePriceMinor\":\($0),\"purchaseCurrency\":\"EUR\"" } ?? ""
        return """
            [{"uuid":"6f1c3c2e-6a43-4c39-9bb6-0f5f8a1e2b3c","cardId":"sv03.5-001","cardLanguage":"en","quantity":\(quantity),
              "finish":"NORMAL","edition":"UNLIMITED","createdAt":"2026-01-01T00:00:00Z"\(pricePart)}]
            """
    }

    private func message(_ body: () throws -> Any) -> String? {
        do { _ = try body(); return nil } catch { return (error as? BackupFormatError)?.message }
    }

    func testJsonRejectsAHugeSetTotal() {
        let sets = #"[{"id":"s","name":"S","language":"en","printedTotal":2000000000,"region":"INTERNATIONAL"}]"#
        XCTAssertEqual(message { try BackupJSON.read(json(sets: sets)) }, "Backup is damaged: printedTotal 2000000000")
        let negative = #"[{"id":"s","name":"S","language":"en","printedTotal":-1}]"#
        XCTAssertEqual(message { try BackupJSON.read(json(sets: negative)) }, "Backup is damaged: printedTotal -1")
        let fine = #"[{"id":"s","name":"S","language":"en","printedTotal":9999}]"#
        XCTAssertEqual(try BackupJSON.read(json(sets: fine)).sets.first?.printedTotal, 9999)
    }

    func testJsonRejectsAHugeQuantityAndPrice() {
        XCTAssertEqual(message { try BackupJSON.read(json(copies: copy(quantity: "100000"))) }, "Backup is damaged: quantity 100000")
        XCTAssertEqual(message { try BackupJSON.read(json(copies: copy(quantity: "9223372036854775807"))) },
                       "Backup is damaged: quantity \(Int.max)")
        XCTAssertEqual(message { try BackupJSON.read(json(copies: copy(price: "9223372036854775807"))) },
                       "Backup is damaged: purchasePriceMinor 9223372036854775807")
        XCTAssertEqual(message { try BackupJSON.read(json(copies: copy(price: "-5"))) }, "Backup is damaged: purchasePriceMinor -5")
        XCTAssertEqual(try BackupJSON.read(json(copies: copy(quantity: "99999", price: "2450"))).copies.first?.quantity, 99_999)
    }

    func testJsonRejectsAHugeAlertThreshold() {
        let alert = """
            [{"uuid":"8a6b3a52-0d55-4bb4-9a4e-2f0c3d1e5a01","cardId":"sv03.5-006","cardLanguage":"de","source":"CARDMARKET",
              "variant":"HOLO","direction":"ABOVE","thresholdMinor":100000000001,"currency":"EUR","createdAt":"2026-11-01T08:00:00Z"}]
            """
        XCTAssertEqual(message { try BackupJSON.read(json(alerts: alert)) }, "Backup is damaged: thresholdMinor 100000000001")
    }

    func testCsvRejectsAHugeSetTotalQuantityAndPrice() {
        let header = "card_id,language,set_id,number,name,set_total,quantity,purchase_price\r\n"
        XCTAssertEqual(message { try BackupCSV.read(header + "a,en,s,1,A,99999999,1,\r\n", now: .epoch) }, "Row 2: printedTotal 99999999")
        XCTAssertEqual(message { try BackupCSV.read(header + "a,en,s,1,A,10,100000,\r\n", now: .epoch) }, "Row 2: quantity 100000")
        XCTAssertEqual(message { try BackupCSV.read(header + "a,en,s,1,A,10,1,99999999999999999\r\n", now: .epoch) },
                       "Row 2: purchase_price 99999999999999999")
    }

    func testSlotGridIsCappedWhateverTheTotal() {
        let slots = buildSetSlots(printedTotal: Int.max, catalogCards: [], copies: [], languages: nil)
        XCTAssertEqual(slots.count, maxSetSlots)
    }

    func testMoneyParseRejectsAnAmountPastInt64InsteadOfTrapping() {
        XCTAssertNil(Money.parseMinor("92233720368547758.08"))
        XCTAssertNil(Money.parseMinor("92233720368547759"))
        XCTAssertNil(Money.parseMinor("9223372036854775807"))
        XCTAssertEqual(Money.parseMinor("92233720368547758.07"), Int64.max)
    }

    func testValueTotalsClampInsteadOfTrapping() {
        let copies = (0..<3).map { i in
            OwnedCopyEntity(uuid: "u\(i)", cardId: "c\(i)", cardLanguage: "en", quantity: 99_999, createdAt: .epoch)
        }
        let prices = Dictionary(uniqueKeysWithValues: copies.map { copy in
            (copy.cardId, [CachedPriceEntity(cardId: copy.cardId, source: .cardmarket, variant: .normal, currency: "EUR",
                                             trend: Int64.max / 2, low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch)])
        })
        let total = PriceSelection.total(copies, pricesByCard: prices, source: .cardmarket)
        XCTAssertEqual(total.amountMinor, Int64.max)
        XCTAssertEqual(total.pricedCopies, 3 * 99_999)
        XCTAssertEqual(Int64.max.saturatingAdd(1), .max)
        XCTAssertEqual(Int64.min.saturatingAdd(-1), .min)
        XCTAssertEqual(Int64.max.saturatingMultiply(-2), .min)
        XCTAssertEqual(Int.max.saturatingAdd(5), .max)
    }
}
