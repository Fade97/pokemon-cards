// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The DAOs whose repositories other tasks port (review, scan, contributions, prices, alerts): their queries, as the
/// Android repository tests (`ScanRepositoriesTest`, `ContributionsTest`, `PricesTest`, `PriceHistoryTest`,
/// `SchemaMigrationTest`) exercise them.
final class OtherDaoTests: XCTestCase {
    private var db: AppDatabase!

    override func setUp() async throws {
        db = try inMemoryDatabase()
        try await db.seedCatalog()
    }

    private func at(_ text: String) -> Instant { Instant.parse(text)! }

    // MARK: Scan session ledger (#163)

    /// Kotlin `theSessionLedgerKeepsEveryHit_andLosesUndoneAndDeletedCopies`.
    func testTheSessionLedgerKeepsEveryHit_andLosesUndoneAndDeletedCopies() async throws {
        let ids = try await db.write { db -> [Int64] in
            var ids: [Int64] = []
            for (i, (cardId, lang)) in [("sv03.5-006", "en"), ("sv03.5-006", "de"), ("sv03.5-025", "de")].enumerated() {
                let id = try CopyDao(db).insert(OwnedCopyEntity(cardId: cardId, cardLanguage: lang, createdAt: Instant(epochMilliseconds: Int64(i + 1))))
                try ScanSessionDao(db).insert(ScanSessionCopyEntity(copyId: id, sessionId: "s1", addedAt: Instant(epochMilliseconds: Int64(i + 1))))
                ids.append(id)
            }
            // An earlier copy outside the session.
            try CopyDao(db).insert(OwnedCopyEntity(cardId: "sv03.5-001", cardLanguage: "en", createdAt: .epoch))
            return ids
        }
        let session = try await first(db.observeSession("s1"))
        XCTAssertEqual(session.map(\.copy.id), Array(ids.reversed()))

        try await db.write { try CopyDao($0).deleteById(ids[0]) }
        let afterUndo = try await first(db.observeSession("s1"))
        XCTAssertEqual(afterUndo.map(\.copy.id), [ids[2], ids[1]])

        let before = try await db.read { try ScanSessionDao($0).otherNumbersInSets("s1", setIds: ["sv03.5", "SV2a"]) }
        XCTAssertEqual(before, [SetNumber(setId: "sv03.5", localId: "001")])
    }

    // MARK: Review queue (#9)

    func testReviewQueue_ordersByQueuedAt_keepsDrafts_andCascadesCandidates() async throws {
        let created = at("2026-11-17T10:00:00Z")
        let (itemA, itemB) = try await db.write { db -> (Int64, Int64) in
            let dao = ReviewDao(db)
            let a = try dao.insertItem(ReviewItemEntity(cropPath: "review/a.jpg", numberRead: "6/165", reason: .similarCards, checkVariant: false, createdAt: created))
            let b = try dao.insertItem(ReviewItemEntity(cropPath: "review/b.jpg", numberRead: nil, reason: .numberNotRead, checkVariant: true, createdAt: created))
            try dao.insertCandidates([
                ReviewCandidateEntity(itemId: a, rank: 0, cardId: "sv03.5-006", cardLanguage: "de", similarity: 0.91),
                ReviewCandidateEntity(itemId: a, rank: 1, cardId: "sv03.5-006", cardLanguage: "en", similarity: 0.9),
                ReviewCandidateEntity(itemId: b, rank: 0, cardId: "SV2a-006", cardLanguage: "ja", similarity: ReviewCandidateEntity.pickedByHand),
            ])
            return (a, b)
        }
        let items = try await first(db.observeReviewItems())
        XCTAssertEqual(items.map(\.id), [itemA, itemB]) // same millisecond: the id breaks the tie
        let count = try await first(db.observeReviewCount())
        XCTAssertEqual(count, 2)
        let candidates = try await first(db.observeReviewCandidates())
        XCTAssertEqual(candidates.map { "\($0.itemId)/\($0.rank)/\($0.card.language)" }, ["\(itemA)/0/de", "\(itemA)/1/en", "\(itemB)/0/ja"])
        XCTAssertEqual(candidates.first?.set.name, "151")
        XCTAssertEqual(candidates.last?.similarity, -1)

        // Skip moves the first item to the back; the draft survives.
        try await db.write { db in
            let dao = ReviewDao(db)
            XCTAssertEqual(try dao.requeue(itemA, queuedAt: created.plus(seconds: 1)), 1)
            XCTAssertEqual(try dao.saveDraft(itemA, rank: 1, finish: .holo, edition: nil, condition: .nearMint, quantity: 2), 1)
            XCTAssertEqual(try dao.saveDraftRank(itemB, rank: 0), 1)
        }
        let requeued = try await first(db.observeReviewItems())
        XCTAssertEqual(requeued.map(\.id), [itemB, itemA])
        let item = try await db.read { try ReviewDao($0).item(itemA) }
        XCTAssertEqual(item?.draftRank, 1)
        XCTAssertEqual(item?.draftFinish, .holo)
        XCTAssertNil(item?.draftEdition)
        XCTAssertEqual(item?.draftCondition, .nearMint)
        XCTAssertEqual(item?.draftQuantity, 2)
        XCTAssertEqual(item?.numberRead, "6/165")
        XCTAssertEqual(item?.reason, .similarCards)

        // Confirm or discard deletes the item and, by CASCADE, its candidates.
        try await db.write { db in
            XCTAssertEqual(try ReviewDao(db).deleteCandidate(itemId: itemA, rank: 1), 1)
            XCTAssertEqual(try ReviewDao(db).candidates(itemId: itemA).map(\.rank), [0])
            XCTAssertEqual(try ReviewDao(db).delete(itemA), 1)
            XCTAssertNil(try ReviewDao(db).candidate(itemId: itemA, rank: 0))
        }
        let left = try await first(db.observeReviewCandidates())
        XCTAssertEqual(left.map(\.itemId), [itemB])
    }

    // MARK: Contributions (#14)

    func testContributions_queueUploadWithdraw() async throws {
        let created = at("2026-11-17T10:00:00Z")
        let (card, notCard) = try await db.write { db -> (Int64, Int64) in
            let dao = ContributionDao(db)
            let card = try dao.insert(ContributionEntity(
                cardId: "sv03.5-006", language: "de", cropPath: "contrib/1.jpg", consentVersion: "2026-11", createdAt: created,
                remoteId: "11111111-1111-4111-8111-111111111111", withdrawToken: "secret-token", predictedCardId: "sv03.5-006",
                predictedLanguage: "en"))
            let notCard = try dao.insert(ContributionEntity(
                cardId: "", language: "", cropPath: "contrib/2.jpg", consentVersion: "2026-11", createdAt: created.plus(seconds: 1),
                remoteId: "22222222-2222-4222-8222-222222222222", withdrawToken: "other-token", kind: ContributionKind.notCard.rawValue))
            return (card, notCard)
        }
        let pending = try await db.read { try ContributionDao($0).pendingUploads().map(\.id) }
        XCTAssertEqual(pending, [card, notCard])

        try await db.write { try ContributionDao($0).markUploaded(card, remoteId: "11111111-1111-4111-8111-111111111111", token: "secret-token", at: created.plus(seconds: 5)) }
        let uploaded = try await db.read { try ContributionDao($0).byId(card) }
        XCTAssertNil(uploaded?.cropPath)
        XCTAssertEqual(uploaded?.uploadedAt, created.plus(seconds: 5))
        XCTAssertEqual(uploaded?.kind, "card")
        XCTAssertEqual(uploaded?.predictedLanguage, "en")
        XCTAssertFalse(uploaded!.description.contains("secret-token")) // the token stays out of logs

        let list = try await first(db.observeContributions())
        XCTAssertEqual(list.map(\.contribution.id), [notCard, card]) // newest first
        XCTAssertEqual(list.last?.cardName, "Card 006")
        XCTAssertEqual(list.last?.localId, "006")
        XCTAssertNil(list.first?.cardName) // not-a-card: no catalog row

        let marked = try await db.write { try ContributionDao($0).requestWithdrawalOfAll() }
        XCTAssertEqual(marked, 2)
        let withdrawals = try await db.read { try ContributionDao($0).pendingWithdrawals().map(\.id) }
        XCTAssertEqual(withdrawals, [card, notCard])
        let noUploads = try await db.read { try ContributionDao($0).pendingUploads() }
        XCTAssertTrue(noUploads.isEmpty)
        try await db.write { db in
            try ContributionDao(db).requestWithdrawal(card)
            XCTAssertEqual(try ContributionDao(db).delete(card), 1)
        }
        let after = try await db.read { try ContributionDao($0).byId(card) }
        XCTAssertNil(after)
    }

    // MARK: Price cache (#11)

    private func price(_ cardId: String, _ variant: PriceVariant, _ trend: Int64, fetchedAt: Instant) -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: cardId, source: .cardmarket, variant: variant, currency: "EUR", trend: trend, low: 1, avg: 2,
            priceDate: fetchedAt.minus(seconds: 3600), fetchedAt: fetchedAt, productId: 42, weekAgoMinor: trend - 1,
            weekAgoDate: LocalDate(year: 2026, month: 11, day: 10)
        )
    }

    /// Kotlin `refresh_waitsOutA429_andReplacesDroppedPrintings` (storage half) and `priceAges`.
    func testReplacePrices_dropsPrintingsAMarketNoLongerLists_andAgesAreTheOldestRow() async throws {
        let old = at("2026-11-16T08:00:00Z"), new = at("2026-11-17T08:00:00Z")
        let rows = [price("c1", .normal, 100, fetchedAt: old), price("c1", .reverseHolo, 200, fetchedAt: new), price("c2", .normal, 300, fetchedAt: new)]
        try await db.write { try CatalogDao($0).upsertPrices(rows) }
        let ages = try await db.read { try CatalogDao($0).priceAges(["c1", "c2", "c3"]) }
        XCTAssertEqual(Set(ages), [PriceAge(cardId: "c1", fetchedAt: old), PriceAge(cardId: "c2", fetchedAt: new)])

        let replacement = [price("c1", .holo, 150, fetchedAt: new)]
        try await db.write { try CatalogDao($0).replacePrices(["c1"], replacement) }
        let c1 = try await first(db.observePrices(cardId: "c1"))
        XCTAssertEqual(c1, [price("c1", .holo, 150, fetchedAt: new)]) // every column round trips
        let all = try await first(db.observeAllPrices())
        XCTAssertEqual(Set(all.map(\.cardId)), ["c1", "c2"])
        let once = try await db.read { try CatalogDao($0).prices("c2") }
        XCTAssertEqual(once.map(\.trend), [300])
    }

    func testReplacePrices_chunksLongIdLists() async throws {
        let ids = (0..<1200).map { "c\($0)" }
        let now = at("2026-11-17T08:00:00Z")
        let rows = ids.map { price($0, .normal, 1, fetchedAt: now) }
        try await db.write { try CatalogDao($0).upsertPrices(rows) }
        try await db.write { try CatalogDao($0).replacePrices(ids, []) }
        let all = try await first(db.observeAllPrices())
        XCTAssertTrue(all.isEmpty)
    }

    // MARK: Price history (#17)

    private func history(_ cardId: String, _ month: String, _ amounts: String) -> PriceHistoryEntity {
        PriceHistoryEntity(cardId: cardId, source: .cardmarket, variant: .normal, month: month, days: "17,18", amounts: amounts)
    }

    func testPriceHistory_replaceMonthKeepsOnlyTheAskedCards_andPruneDropsOldMonths() async throws {
        let fetched = at("2026-11-17T08:00:00Z")
        let october = [history("a", "2026-10", "1,2"), history("b", "2026-10", "3,4")]
        let november = [history("a", "2026-11", "5,6")]
        try await db.write { db in
            let dao = PriceHistoryDao(db)
            try dao.replaceMonth("2026-10", cardIds: ["a", "b"], rows: october, fetchedAt: fetched)
            try dao.replaceMonth("2026-11", cardIds: ["a"], rows: november, fetchedAt: fetched)
            // The market stopped pricing b: its old series must not linger.
            try dao.replaceMonth("2026-10", cardIds: ["b"], rows: [], fetchedAt: fetched.plus(seconds: 60))
        }
        let all = try await first(db.observeAllPriceHistory(fromMonth: "2026-10"))
        XCTAssertEqual(Set(all.map { "\($0.cardId) \($0.month) \($0.amounts)" }), ["a 2026-10 1,2", "a 2026-11 5,6"])
        let card = try await first(db.observePriceHistory(cardId: "a", fromMonth: "2026-11"))
        XCTAssertEqual(card, [history("a", "2026-11", "5,6")])
        let fetches = try await db.read { try PriceHistoryDao($0).fetchesSince("2026-10") }
        XCTAssertEqual(Set(fetches.map { "\($0.cardId) \($0.month)" }), ["a 2026-10", "b 2026-10", "a 2026-11"])
        XCTAssertEqual(fetches.first { $0.cardId == "b" }?.fetchedAt, fetched.plus(seconds: 60))

        try await db.write { try PriceHistoryDao($0).pruneBefore("2026-11") }
        let pruned = try await first(db.observeAllPriceHistory(fromMonth: "2000-01"))
        XCTAssertEqual(pruned.map(\.month), ["2026-11"])
        let prunedFetches = try await db.read { try PriceHistoryDao($0).fetchesSince("2000-01") }
        XCTAssertEqual(prunedFetches.map(\.month), ["2026-11"])
    }

    // MARK: Price alerts (#76)

    func testPriceAlertStore_savesUpdatesAndDeletes_inCreationOrder() async throws {
        let store = GRDBPriceAlertStore(database: db)
        func alert(_ uuid: String, created: String) -> PriceAlert {
            PriceAlert(
                uuid: uuid, cardId: "sv03.5-006", cardLanguage: "de", source: .cardmarket, variant: .holo, direction: .above,
                thresholdMinor: 5000, currency: "EUR", createdAt: at(created), triggeredAt: nil, armed: true
            )
        }
        var updates = store.observeAll().makeAsyncIterator()
        let empty = await updates.next()
        XCTAssertEqual(empty, [])

        try await store.save(alert("b", created: "2026-11-02T08:00:00Z"))
        try await store.save(alert("a", created: "2026-11-01T08:00:00Z"))
        var latest = await updates.next()
        while latest?.count != 2 { latest = await updates.next() }
        XCTAssertEqual(latest?.map(\.uuid), ["a", "b"])
        let count = try await store.count()
        XCTAssertEqual(count, 2)

        var fired = alert("a", created: "2026-11-01T08:00:00Z")
        fired.armed = false
        fired.triggeredAt = at("2026-11-18T06:00:00Z")
        // An alert deleted meanwhile is skipped, as Room's @Update does.
        try await store.update([fired, alert("gone", created: "2026-11-03T08:00:00Z")])
        let all = try await store.all()
        XCTAssertEqual(all, [fired, alert("b", created: "2026-11-02T08:00:00Z")])

        try await store.delete(uuid: "b")
        let left = try await store.all()
        XCTAssertEqual(left.map(\.uuid), ["a"])
    }

    // MARK: Wishlist

    func testWishlistInsert_isIgnoredForAPrintOnTheListAlready() async throws {
        let created = at("2026-11-17T08:00:00Z")
        let (firstId, again) = try await db.write { db -> (Int64, Int64) in
            let dao = WishlistDao(db)
            let firstId = try dao.insert(WantedCardEntity(cardId: "sv03.5-025", cardLanguage: "de", createdAt: created))
            let again = try dao.insert(WantedCardEntity(cardId: "sv03.5-025", cardLanguage: "de", createdAt: created))
            return (firstId, again)
        }
        XCTAssertGreaterThan(firstId, 0)
        XCTAssertEqual(again, -1)
        let all = try await db.read { try WishlistDao($0).all() }
        XCTAssertEqual(all.count, 1)
        let uuid = all[0].uuid
        let byUuid = try await db.read { try WishlistDao($0).byUuid(uuid) }
        XCTAssertEqual(byUuid, all[0])
        let removed = try await db.write { try WishlistDao($0).delete(cardId: "sv03.5-025", language: "de") }
        XCTAssertEqual(removed, 1)
    }

    // MARK: Collections

    func testMembershipUuids_coverOnlyCustomCollections_andCascadeWithTheirCopy() async throws {
        let created = at("2026-11-17T08:00:00Z")
        let (copyId, binderUuid, copyUuid) = try await db.write { db -> (Int64, String, String) in
            let copy = OwnedCopyEntity(cardId: "sv03.5-006", cardLanguage: "de", createdAt: created)
            let copyId = try CopyDao(db).insert(copy)
            let binder = CollectionEntity.newCustom(name: "Binder", description: nil, now: created)
            let binderId = try CollectionDao(db).insert(binder)
            let set = CollectionEntity(name: "151", kind: .set, setId: "sv03.5", updatedAt: created)
            let setId = try CollectionDao(db).insert(set)
            try CollectionDao(db).addCopy(CollectionCopyCrossRef(collectionId: binderId, copyId: copyId))
            try CollectionDao(db).addCopy(CollectionCopyCrossRef(collectionId: setId, copyId: copyId))
            return (copyId, binder.uuid, copy.uuid)
        }
        let memberships = try await db.read { try CollectionDao($0).membershipUuids() }
        XCTAssertEqual(memberships, [MembershipUuids(collectionUuid: binderUuid, copyUuid: copyUuid)])
        let custom = try await db.read { try CollectionDao($0).allCustom().map(\.name) }
        XCTAssertEqual(custom, ["Binder"])

        try await db.write { try CopyDao($0).deleteById(copyId) }
        let all = try await first(db.observeAllMemberships())
        XCTAssertTrue(all.isEmpty)
    }

    func testStoredForms_matchRoomsConverters() async throws {
        let copy = OwnedCopyEntity(
            cardId: "sv03.5-006", cardLanguage: "de", finish: .reverseHolo, edition: .firstEdition, condition: .lightlyPlayed,
            purchasePriceCents: 1234, purchaseCurrency: "EUR", purchaseDate: LocalDate(year: 2026, month: 3, day: 12),
            createdAt: Instant(epochMilliseconds: 1_763_373_600_123)
        )
        try await db.write { db in
            try CopyDao(db).insert(copy)
            try CatalogDao(db).upsertCards([
                CardEntity(id: "x-1", setId: "sv03.5", localId: "007", name: "n", language: "en", printings: Printings.ofKeys(["firstEdition", "holo"])),
            ])
        }
        let copyRow = try await db.textRows(sql: """
            SELECT finish, edition, condition, grader, createdAt, typeof(createdAt), updatedAt, purchaseDate, purchasePriceCents
            FROM owned_copies
            """)
        XCTAssertEqual(copyRow, [["REVERSE_HOLO", "FIRST_EDITION", "LIGHTLY_PLAYED", nil, "1763373600123", "integer", "1763373600123", "2026-03-12", "1234"]])
        let cardRow = try await db.textRows(sql: "SELECT printings, numberKey, retired, typeof(retired), energyType FROM cards WHERE id = 'x-1'")
        XCTAssertEqual(cardRow, [["holo,firstEdition", "7", "0", "integer", nil]])
        let setRow = try await db.textRows(sql: "SELECT region, retired FROM card_sets WHERE id = 'SV2a'")
        XCTAssertEqual(setRow, [["JP", "0"]])
    }
}
