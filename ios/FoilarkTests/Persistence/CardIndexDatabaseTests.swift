// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `data/db/CardIndexDatabaseTest.kt`.
final class CardIndexDatabaseTests: XCTestCase {
    private var db: AppDatabase!
    private var tick: Int64 = 0

    override func setUp() async throws {
        db = try inMemoryDatabase()
        tick = 0
    }

    /// 151 (international, 165 cards) in EN and DE, and SV2a (JP, 165 cards), all "Common".
    private func seedCatalog() async throws {
        try await db.write { db in
            let dao = CatalogDao(db)
            try dao.upsertSets([
                CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international),
                CardSetEntity(id: "SV2a", name: "ポケモンカード151", series: "SV", language: "ja", printedTotal: 165, region: .jp),
            ])
            func card(_ id: String, _ setId: String, _ localId: String, _ lang: String, _ type: EnergyType) -> CardEntity {
                CardEntity(id: id, setId: setId, localId: localId, name: "Card \(localId)", language: lang, rarity: "Common", energyType: type)
            }
            try dao.upsertCards([
                card("sv03.5-001", "sv03.5", "001", "en", .grass),
                card("sv03.5-004", "sv03.5", "004", "en", .fire),
                card("sv03.5-006", "sv03.5", "006", "en", .fire),
                card("sv03.5-006", "sv03.5", "006", "de", .fire),
                card("sv03.5-025", "sv03.5", "025", "de", .lightning),
                card("SV2a-006", "SV2a", "006", "ja", .fire),
            ])
        }
    }

    @discardableResult
    private func own(_ cardId: String, _ lang: String, quantity: Int = 1) async throws -> Int64 {
        tick += 1
        let copy = OwnedCopyEntity(cardId: cardId, cardLanguage: lang, quantity: quantity, createdAt: Instant(epochMilliseconds: tick))
        return try await db.write { try CopyDao($0).insert(copy) }
    }

    private func collection(_ name: String, _ kind: CollectionKind) -> CollectionEntity {
        tick += 1
        return CollectionEntity(name: name, kind: kind, updatedAt: Instant(epochMilliseconds: tick))
    }

    func testSetCompletion_countsDistinctNumbersAcrossLanguages() async throws {
        try await seedCatalog()
        try await own("sv03.5-001", "en")
        try await own("sv03.5-006", "en", quantity: 2)
        try await own("sv03.5-006", "de") // same number in another language counts once
        try await own("sv03.5-025", "de")
        try await own("SV2a-006", "ja")

        let all = try await first(db.observeSetCompletion(languages: ["en", "de", "ja"]))

        XCTAssertEqual(all.map(\.setId), ["sv03.5", "SV2a"]) // international before JP
        XCTAssertEqual(all[0].ownedNumbers, 3) // 001, 006, 025
        XCTAssertEqual(all[0].printedTotal, 165)
        XCTAssertEqual(all[0].copies, 5) // 1 + 2 + 1 + 1
        XCTAssertEqual(all[1].ownedNumbers, 1)
        XCTAssertEqual(all[1].region, .jp)
    }

    func testSetCompletion_languageFilter() async throws {
        try await seedCatalog()
        try await own("sv03.5-001", "en")
        try await own("sv03.5-006", "de")
        try await own("sv03.5-025", "de")
        try await own("SV2a-006", "ja")

        let english = try await first(db.observeSetCompletion(languages: ["en"]))
        XCTAssertEqual(english.map(\.ownedNumbers), [1])
        let german = try await first(db.observeSetCompletion(languages: ["de"]))
        XCTAssertEqual(german.map(\.ownedNumbers), [2])
        let japanese = try await first(db.observeSetCompletion(languages: ["ja"]))
        XCTAssertEqual(japanese.map(\.setId), ["SV2a"])
        let french = try await first(db.observeSetCompletion(languages: ["fr"]))
        XCTAssertEqual(french, [])
    }

    func testAllCopies_joinCardAndSet_newestFirst() async throws {
        try await seedCatalog()
        try await own("sv03.5-001", "en")
        let graded = OwnedCopyEntity(
            cardId: "sv03.5-006", cardLanguage: "de", finish: .holo, edition: .firstEdition, condition: nil, grader: .psa,
            grade: "9", purchasePriceCents: 8500, purchaseCurrency: "EUR", purchaseDate: LocalDate(year: 2026, month: 6, day: 20),
            createdAt: Instant(epochMilliseconds: 100)
        )
        try await db.write { try CopyDao($0).insert(graded) }

        let all = try await first(db.observeAllCopies())

        XCTAssertEqual(all.count, 2)
        let top = all[0]
        XCTAssertEqual(top.card.id, "sv03.5-006")
        XCTAssertEqual(top.card.language, "de")
        XCTAssertEqual(top.set.name, "151")
        XCTAssertEqual(top.copy.grader, .psa)
        XCTAssertEqual(top.copy.finish, .holo)
        XCTAssertEqual(top.copy.edition, .firstEdition)
        XCTAssertNil(top.copy.condition)
        XCTAssertEqual(top.copy.purchaseDate, LocalDate(year: 2026, month: 6, day: 20))
        XCTAssertEqual(all[1].copy.condition, .nearMint)
        // Every field survives the round trip.
        var expected = graded
        expected.id = top.copy.id
        XCTAssertEqual(top.copy, expected)
    }

    func testCustomCollection_listsItsCopiesAndCounts() async throws {
        try await seedCatalog()
        let a = try await own("sv03.5-001", "en", quantity: 3)
        let b = try await own("sv03.5-006", "de")
        try await own("sv03.5-025", "de") // not in the binder
        let binderRow = collection("Trade binder", .custom)
        let wishlistRow = collection("Wishlist", .custom)
        let allRow = collection("All cards", .all)
        let binder = try await db.write { db in
            let dao = CollectionDao(db)
            let id = try dao.insert(binderRow)
            try dao.insert(wishlistRow)
            try dao.insert(allRow)
            try dao.addCopy(CollectionCopyCrossRef(collectionId: id, copyId: a))
            try dao.addCopy(CollectionCopyCrossRef(collectionId: id, copyId: b))
            try dao.addCopy(CollectionCopyCrossRef(collectionId: id, copyId: b)) // ignored duplicate
            return id
        }

        let inBinder = try await first(db.observeCopiesInCollection(binder))
        XCTAssertEqual(inBinder.map(\.copy.id), [b, a])

        let summaries = try await first(db.observeCustomCollections())
        XCTAssertEqual(summaries.map(\.name), ["Trade binder", "Wishlist"])
        XCTAssertEqual(summaries.map(\.cards), [4, 0])
    }

    func testDeletingCopy_removesItFromCollections() async throws {
        try await seedCatalog()
        let id = try await own("sv03.5-001", "en")
        let binderRow = collection("Binder", .custom)
        let binder = try await db.write { db in
            let collectionId = try CollectionDao(db).insert(binderRow)
            try CollectionDao(db).addCopy(CollectionCopyCrossRef(collectionId: collectionId, copyId: id))
            return collectionId
        }

        let copy = try await first(db.observeAllCopies())[0].copy
        try await db.write { try CopyDao($0).delete(copy) }

        let inBinder = try await first(db.observeCopiesInCollection(binder))
        XCTAssertEqual(inBinder, [])
    }

    func testUpsertingCatalog_keepsOwnedCopies() async throws {
        try await seedCatalog()
        try await own("sv03.5-006", "en")

        try await seedCatalog() // a language-pack update rewrites the same rows

        let all = try await first(db.observeAllCopies())
        XCTAssertEqual(all.count, 1)
    }

    func testCopies_haveStableUniqueUuids() async throws {
        try await seedCatalog()
        let firstId = try await own("sv03.5-001", "en")
        try await own("sv03.5-001", "en")
        let stored = try await first(db.observeAllCopies()).map(\.copy)

        XCTAssertNotEqual(stored[0].uuid, stored[1].uuid)
        let uuid = stored.first { $0.id == firstId }!.uuid
        let byUuid = try await db.read { try CopyDao($0).byUuid(uuid) }
        XCTAssertEqual(byUuid?.id, firstId)
        XCTAssertEqual(byUuid?.createdAt, byUuid?.updatedAt) // a new copy was last changed when it was created

        // An import that brings the same uuid again must update, not duplicate.
        var duplicate = stored[0]
        duplicate.id = 0
        let again = duplicate
        let database: AppDatabase = db
        await assertConstraintViolation {
            let _: Int64 = try await database.write { db -> Int64 in try CopyDao(db).insert(again) }
        }
    }

    func testCachedPrices_keepEveryPrintingOfACard() async throws {
        func price(_ source: PriceSource, _ variant: PriceVariant, _ trend: Int64) -> CachedPriceEntity {
            CachedPriceEntity(
                cardId: "sv03.5-006", source: source, variant: variant, currency: source == .cardmarket ? "EUR" : "USD",
                trend: trend, low: nil, avg: nil, priceDate: Instant.parse("2026-11-16T02:00:00Z"),
                fetchedAt: Instant.parse("2026-11-16T08:00:00Z")!
            )
        }
        let firstNight = [
            price(.cardmarket, .normal, 120), price(.cardmarket, .reverseHolo, 240),
            price(.tcgplayer, .normal, 80), price(.tcgplayer, .reverseHolo, 160),
        ]
        let nextNight = [price(.cardmarket, .normal, 130)]
        try await db.write { db in
            try CatalogDao(db).upsertPrices(firstNight)
            try CatalogDao(db).upsertPrices(nextNight)
        }

        let prices = try await first(db.observePrices(cardId: "sv03.5-006"))
        let trends = Dictionary(uniqueKeysWithValues: prices.map { ("\($0.source)/\($0.variant)", $0.trend) })
        XCTAssertEqual(trends.count, 4)
        XCTAssertEqual(trends["cardmarket/normal"], 130)
        XCTAssertEqual(trends["cardmarket/reverseHolo"], 240)
        XCTAssertEqual(prices.first { $0.source == .cardmarket && $0.variant == .normal }, price(.cardmarket, .normal, 130))
    }

    func testRetiredCard_keepsItsCopies_andCannotBeDeleted() async throws {
        try await seedCatalog()
        try await own("sv03.5-006", "en")

        try await db.write { db in
            try CatalogDao(db).upsertCards([
                CardEntity(id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Card 006", language: "en", retired: true),
            ])
        }
        let copy = try await first(db.observeAllCopies())
        XCTAssertEqual(copy.count, 1)
        XCTAssertTrue(copy[0].card.retired)

        let database: AppDatabase = db
        await assertConstraintViolation {
            try await database.execute(sql: "DELETE FROM cards WHERE id = 'sv03.5-006' AND language = 'en'")
        }
    }

    /// Room's `Flow` contract: a new value after every write that touches the query's tables.
    func testObservationEmitsTheCurrentValueAndAgainAfterEveryChange() async throws {
        try await seedCatalog()
        var updates = db.observeCardCount().makeAsyncIterator()
        let start = await updates.next()
        XCTAssertEqual(start, 0)

        try await own("sv03.5-001", "en", quantity: 2)
        let afterInsert = await updates.next()
        XCTAssertEqual(afterInsert, 2)

        try await own("sv03.5-006", "de")
        let afterSecond = await updates.next()
        XCTAssertEqual(afterSecond, 3)

        try await db.write { try CopyDao($0).deleteById(1) }
        let afterDelete = await updates.next()
        XCTAssertEqual(afterDelete, 1)
    }

    /// Joined observations follow every table they read: a catalog rename shows on the copy rows.
    func testJoinedObservationFollowsTheCatalogToo() async throws {
        try await seedCatalog()
        try await own("sv03.5-006", "de")
        var updates = db.observeAllCopies().makeAsyncIterator()
        let before = await updates.next()
        XCTAssertEqual(before?.first?.set.name, "151")

        try await db.write { db in
            try CatalogDao(db).upsertSets([
                CardSetEntity(id: "sv03.5", name: "Pokémon 151", series: "SV", language: "de", printedTotal: 165, region: .international),
            ])
        }
        let after = await updates.next()
        XCTAssertEqual(after?.first?.set.name, "Pokémon 151")
    }
}
