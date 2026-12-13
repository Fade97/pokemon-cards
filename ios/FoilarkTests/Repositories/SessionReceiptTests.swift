// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `data/scan/SessionReceiptTest.kt`, plus the receipt read from the session ledger in the database.
final class SessionReceiptTests: XCTestCase {
    private let sv151 = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international)
    private var nextId: Int64 = 1

    private func copy(_ localId: String, language: String = "en", quantity: Int = 1, finish: Finish = .normal) -> CopyWithCard {
        defer { nextId += 1 }
        return CopyWithCard(
            copy: OwnedCopyEntity(id: nextId, cardId: "sv03.5-\(localId)", cardLanguage: language, quantity: quantity, finish: finish, createdAt: .epoch),
            card: card("sv03.5-\(localId)", "sv03.5", localId, language),
            set: sv151
        )
    }

    private func price(_ cardId: String, _ minor: Int64, date: String = "2026-11-17T02:00:00Z", source: PriceSource = .cardmarket, currency: String = "EUR") -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: cardId, source: source, variant: .normal, currency: currency, trend: minor, low: nil, avg: nil,
            priceDate: Instant.parse(date), fetchedAt: .epoch
        )
    }

    private var prices: [String: [CachedPriceEntity]] {
        [
            "sv03.5-006": [price("sv03.5-006", 4000, date: "2026-11-18T02:00:00Z")],
            "sv03.5-025": [price("sv03.5-025", 120)],
        ]
    }

    func testReceipt_valuesLikeTheCollection_andNamesTheBestFind() {
        let session = [copy("025", quantity: 2), copy("006"), copy("099")]
        let receipt = SessionReceipt.build(session: session, before: [], pricesByCard: prices, source: .cardmarket)

        XCTAssertEqual(receipt.cards, 4)
        XCTAssertEqual(receipt.value, CollectionValue(amountMinor: 4240, source: .cardmarket, unpricedCopies: 1, pricedCopies: 3))
        // The same total Collections shows for these copies.
        XCTAssertEqual(receipt.value, PriceSelection.total(session.map(\.copy), pricesByCard: prices, source: .cardmarket))
        XCTAssertEqual(receipt.bestFind?.card.localId, "006")
        XCTAssertEqual(receipt.priceDate, Instant.parse("2026-11-17T02:00:00Z")) // the oldest of its quotes
        // Most valuable first, the unpriced print last; two copies of one print are one line.
        XCTAssertEqual(receipt.lines.map { "\($0.card.localId)x\($0.copies)" }, ["006x1", "025x2", "099x1"])
        XCTAssertNil(receipt.lines.last?.quote)
    }

    func testNewSlots_countOnlyNumbersNobodyOwnedBefore_acrossLanguages() {
        // 006 was owned in German before; 025 twice this session is one slot; 6 and 006 are the same number.
        let session = [copy("006"), copy("025"), copy("025", language: "de"), copy("099")]
        let receipt = SessionReceipt.build(
            session: session, before: [SetNumber(setId: "sv03.5", localId: "6")], pricesByCard: prices, source: .cardmarket
        )
        XCTAssertEqual(receipt.newSlots, 2)
        XCTAssertEqual(receipt.sets, 1)
    }

    func testTcgplayerReceipt_neverValuesAGermanCopyInUsd() {
        let tcg = ["sv03.5-025": [price("sv03.5-025", 120, source: .tcgplayer, currency: "USD")]]
        let receipt = SessionReceipt.build(session: [copy("025", language: "de")], before: [], pricesByCard: tcg, source: .tcgplayer)
        XCTAssertEqual(receipt.value.pricedCopies, 0)
        XCTAssertEqual(receipt.value.unpricedCopies, 1)
        XCTAssertNil(receipt.bestFind)
    }

    func testAnEmptySession_isEmpty() {
        XCTAssertTrue(SessionReceipt.build(session: [], before: [], pricesByCard: prices, source: .cardmarket).isEmpty)
    }

    /// The repository half (Android `ScanViewModel.receipt`): the ledger as the collection is now, the slots other
    /// copies filled before, and the cached prices.
    func testTheReceiptOfASessionReadsTheLedgerAndThePricesFromTheDatabase() async throws {
        let db = try inMemoryDatabase()
        try await db.seedCatalog()
        let scans = ScanRepository(database: db)
        let sessions = ScanSessionRepository(database: db)
        // Owned before the session: German 006.
        try await db.write { try CopyDao($0).insert(OwnedCopyEntity(cardId: "sv03.5-006", cardLanguage: "de", createdAt: .epoch)) }
        let cached = price("sv03.5-006", 4000)
        try await db.write { try CatalogDao($0).upsertPrices([cached]) }

        try await scans.addHit(refCard("006", lang: "en"), sessionId: "s1")
        try await scans.addHit(refCard("025", lang: "de"), sessionId: "s1")
        let undone = try await scans.addHit(refCard("001", lang: "en"), sessionId: "s1").copyId
        try await scans.undo(copyId: undone)

        let receipt = try await first(sessions.observeReceipt("s1", source: .cardmarket))
        XCTAssertEqual(receipt.cards, 2)
        XCTAssertEqual(receipt.newSlots, 1) // 025; 006 was owned before
        XCTAssertEqual(receipt.bestFind?.card.localId, "006")
        XCTAssertEqual(receipt.value.amountMinor, 4000)
        XCTAssertEqual(receipt.value.unpricedCopies, 1)

        let other = try await first(sessions.observeReceipt("nope", source: .cardmarket))
        XCTAssertTrue(other.isEmpty)
    }
}
