// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `data/scan/ScanRepositoriesTest.kt` against the in-memory GRDB database.
final class ScanRepositoriesTests: XCTestCase {
    private var db: AppDatabase!
    private var clock: MillisClock!
    private var scans: ScanRepository!
    private var queue: ReviewQueueRepository!
    private var dir: URL!

    override func setUp() async throws {
        db = try inMemoryDatabase()
        clock = MillisClock(1_000)
        dir = makeRepositoryTestDirectory()
        scans = ScanRepository(database: db, clock: clock.function)
        queue = ReviewQueueRepository(database: db, filesDir: dir, clock: clock.function)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func count() async throws -> Int { try await first(queue.observeCount()) }

    private func items() async throws -> [ReviewItem] { try await first(queue.observeItems()) }

    func testTheSessionLedgerKeepsEveryHit_andLosesUndoneAndDeletedCopies() async throws {
        let first1 = try await scans.addHit(refCard("006"), sessionId: "s1").copyId
        let second = try await scans.addHit(refCard("007"), sessionId: "s1").copyId
        let third = try await scans.addHit(refCard("008"), sessionId: "s1").copyId
        try await scans.addHit(refCard("009"), sessionId: "s2")
        try await scans.addFromScan(refCard("010"))

        let session = try await first(db.observeSession("s1"))
        XCTAssertEqual(Set(session.map(\.copy.id)), [first1, second, third])
        let undone = try await scans.undo(copyId: third)
        XCTAssertTrue(undone)
        try await db.deleteCopy(first1)
        let after = try await first(db.observeSession("s1"))
        XCTAssertEqual(after.map(\.copy.id), [second])
    }

    func testAScanFindsAWishlistEntryOnlyWithTheFirstCopyOfThatPrint() async throws {
        // A wishlist entry points at a catalog print, so the card has to be known first.
        try await db.ensureCatalog([refCard("006")])
        try await db.write { try WishlistDao($0).insert(WantedCardEntity(cardId: "sv03.5-006", cardLanguage: "de", createdAt: .epoch)) }

        let found = try await scans.addHit(refCard("006")).wishlistFound
        XCTAssertTrue(found)
        // Owned now: a second copy finds nothing, and neither does the English print, which wasn't wanted.
        let again = try await scans.addHit(refCard("006")).wishlistFound
        XCTAssertFalse(again)
        let english = try await scans.addHit(refCard("006", lang: "en")).wishlistFound
        XCTAssertFalse(english)
    }

    func testScannedCardIsAddedWithDefaultsAndUndoRemovesIt() async throws {
        let id = try await scans.addFromScan(refCard("006"))
        let copies = try await db.allCopies()
        XCTAssertEqual(copies.count, 1)
        let only = try XCTUnwrap(copies.first)
        XCTAssertEqual(only.copy.cardId, "sv03.5-006")
        XCTAssertEqual(only.copy.cardLanguage, "de")
        XCTAssertEqual(only.copy.quantity, 1)
        XCTAssertEqual(only.copy.finish, .normal)
        XCTAssertEqual(only.copy.edition, .unlimited)
        XCTAssertEqual(only.copy.condition, .nearMint)
        XCTAssertEqual(only.card.name, "Card 006")
        XCTAssertEqual(only.set.region, .international)
        let undone = try await scans.undo(copyId: id)
        XCTAssertTrue(undone)
        let twice = try await scans.undo(copyId: id)
        XCTAssertFalse(twice)
        let left = try await db.allCopies()
        XCTAssertTrue(left.isEmpty)
    }

    func testAJapaneseScanGoesIntoAJapaneseSet() async throws {
        try await scans.addFromScan(refCard("006", lang: "ja", set: "SV2a"))
        let only = try await XCTUnwrapAsync(try await db.allCopies().first)
        XCTAssertEqual(only.set.region, .jp)
    }

    func testACardPrintedInOneFinishIsAddedWithThatFinish_othersKeepTheDefault() async throws {
        try await scans.addFromScan(refCard("006", printings: ["holo"]))
        try await scans.addFromScan(refCard("199", printings: ["reverse"]))
        // 1st edition is a print run, not a finish: a holo-only WotC rare is still holo.
        try await scans.addFromScan(refCard("004", set: "base1", printings: ["holo", "firstEdition"]))
        try await scans.addFromScan(refCard("001", printings: ["normal", "reverse"]))
        try await scans.addFromScan(refCard("002", printings: ["reverse", "holo"]))
        try await scans.addFromScan(refCard("003", printings: nil))
        let copies = try await db.allCopies()
        let finishes = Dictionary(uniqueKeysWithValues: copies.map { ($0.copy.cardId, $0.copy.finish) })
        XCTAssertEqual(finishes, [
            "sv03.5-006": .holo, "sv03.5-199": .reverseHolo, "base1-004": .holo,
            "sv03.5-001": .normal, "sv03.5-002": .normal, "sv03.5-003": .normal,
        ])
        // The gap-filling catalog row keeps the printings too, and the finish stays editable.
        let holo = try XCTUnwrap(copies.first { $0.copy.cardId == "sv03.5-006" })
        XCTAssertEqual(holo.card.printings?.onlyFinish, .holo)
        let changed = try await scans.setVariant(copyId: holo.copy.id, finish: .reverseHolo, edition: .unlimited, condition: .nearMint)
        XCTAssertTrue(changed)
        let stored = try await db.copy(holo.copy.id)
        XCTAssertEqual(stored?.finish, .reverseHolo)
    }

    /// Android checks this through `ReviewDraft.forCard` (a UI type); here the candidate keeps the card's printings,
    /// which is what the draft reads its finish from.
    func testAReviewCandidatePrintedInOneFinishKeepsItsPrintings() async throws {
        try await queue.enqueue(
            cropJpeg: Data([9]),
            candidates: [
                Match(index: 0, card: refCard("006", printings: ["holo"]), similarity: 0.6),
                Match(index: 1, card: refCard("001", printings: ["normal", "reverse"]), similarity: 0.5),
            ],
            reading: nil, reason: .numberNotRead, checkVariant: false
        )
        let candidates = try await XCTUnwrapAsync(try await items().first).candidates
        let byRank = Dictionary(uniqueKeysWithValues: candidates.map { ($0.rank, $0.card.printings) })
        XCTAssertEqual(byRank[0]??.onlyFinish ?? .normal, .holo)
        XCTAssertEqual(byRank[1]??.onlyFinish ?? .normal, .normal)
    }

    func testScanningTheSameCardTwiceMakesTwoCopies() async throws {
        try await scans.addFromScan(refCard("006"))
        try await scans.addFromScan(refCard("006"))
        let copies = try await db.allCopies()
        XCTAssertEqual(copies.count, 2)
    }

    func testCatalogDataFromLanguagePacksIsNotOverwritten() async throws {
        try await db.write {
            try CatalogDao($0).upsertSets([
                CardSetEntity(id: "sv03.5", name: "Pokémon 151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international),
            ])
        }
        try await scans.addFromScan(refCard("006"))
        let set = try await XCTUnwrapAsync(try await db.allCopies().first).set
        XCTAssertEqual(set.name, "Pokémon 151")
        XCTAssertEqual(set.series, "Scarlet & Violet")
    }

    func testEnqueueStoresCropTopThreeCandidatesAndCounts() async throws {
        let crop = Data([1, 2, 3])
        let candidates = [
            Match(index: 0, card: refCard("006"), similarity: 0.71),
            Match(index: 1, card: refCard("006", lang: "en"), similarity: 0.70),
            Match(index: 2, card: refCard("199"), similarity: 0.40),
            Match(index: 3, card: refCard("025"), similarity: 0.30),
        ]
        let id = try await queue.enqueue(
            cropJpeg: crop, candidates: candidates, reading: NumberReading(number: "6", total: "165"), reason: .similarCards,
            checkVariant: false
        )

        let item = try await XCTUnwrapAsync(try await db.reviewItem(id))
        XCTAssertEqual(item.numberRead, "6/165")
        XCTAssertEqual(item.reason, .similarCards)
        XCTAssertFalse(item.cropPath.hasPrefix("/"))
        XCTAssertEqual(try Data(contentsOf: queue.cropFile(item)), crop)
        let stored = try await db.reviewCandidates()
        XCTAssertEqual(stored.map { "\($0.card.language)/\($0.card.id)" }, ["de/sv03.5-006", "en/sv03.5-006", "de/sv03.5-199"])
        let waiting = try await count()
        XCTAssertEqual(waiting, 1)
    }

    func testEnqueueWithoutCandidatesIsRefusedAndLeavesNoCrop() async throws {
        do {
            try await queue.enqueue(cropJpeg: Data([1]), candidates: [], reading: nil, reason: .numberNotRead, checkVariant: false)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? ReviewQueueError, .noCandidates)
        }
        let crops = (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("review").path)) ?? []
        XCTAssertTrue(crops.isEmpty)
    }

    private func enqueueOne(_ localId: String = "006", checkVariant: Bool = false) async throws -> Int64 {
        try await queue.enqueue(
            cropJpeg: Data([9]),
            candidates: [
                Match(index: 0, card: refCard(localId), similarity: 0.6),
                Match(index: 1, card: refCard(localId, lang: "en"), similarity: 0.59),
            ],
            reading: nil, reason: .numberNotRead, checkVariant: checkVariant
        )
    }

    func testConfirmSavesTheChosenCandidateVariantConditionAndQuantity() async throws {
        let id = try await enqueueOne()
        let crop = queue.cropFile(try await XCTUnwrapAsync(try await db.reviewItem(id)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: crop.path))

        try await queue.confirm(itemId: id, rank: 1, finish: .reverseHolo, edition: .firstEdition, condition: .lightlyPlayed, quantity: 3)

        let copy = try await XCTUnwrapAsync(try await db.allCopies().first).copy
        XCTAssertEqual(copy.cardLanguage, "en")
        XCTAssertEqual(copy.finish, .reverseHolo)
        XCTAssertEqual(copy.edition, .firstEdition)
        XCTAssertEqual(copy.condition, .lightlyPlayed)
        XCTAssertEqual(copy.quantity, 3)
        let waiting = try await count()
        XCTAssertEqual(waiting, 0)
        let left = try await items()
        XCTAssertTrue(left.isEmpty)
        let candidates = try await db.reviewCandidates()
        XCTAssertTrue(candidates.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: crop.path))
    }

    func testACardPickedInSearchBecomesACandidateReplacesAnEarlierPickAndCanBeConfirmed() async throws {
        let id = try await enqueueOne(checkVariant: true)
        try await db.ensureCatalog([refCard("025"), refCard("026")])

        // A pipeline match found in search moves to the hand-pick slot, so the choice is stored (#140).
        let moved = try await queue.pickCard(itemId: id, cardId: "sv03.5-006", language: "en")
        XCTAssertEqual(moved, PickedCandidate(rank: 3, checkVariant: true))
        var candidates = try await XCTUnwrapAsync(try await items().first).candidates
        XCTAssertEqual(candidates.map(\.rank), [0, 3])
        XCTAssertEqual(candidates.last?.card.language, "en")
        let pick025 = try await queue.pickCard(itemId: id, cardId: "sv03.5-025", language: "de")
        XCTAssertEqual(pick025, PickedCandidate(rank: 3, checkVariant: true))
        let pick026 = try await queue.pickCard(itemId: id, cardId: "sv03.5-026", language: "de") // #129: replaces 025
        XCTAssertEqual(pick026, PickedCandidate(rank: 3, checkVariant: true))
        candidates = try await XCTUnwrapAsync(try await items().first).candidates
        XCTAssertEqual(candidates.map(\.rank), [0, 3])
        XCTAssertEqual(candidates.last?.card.id, "sv03.5-026")
        XCTAssertEqual(candidates.last?.similarity, ReviewCandidateEntity.pickedByHand)

        try await queue.confirm(itemId: id, rank: 3, finish: .holo, edition: .unlimited, condition: .nearMint, quantity: 1)
        let copy = try await XCTUnwrapAsync(try await db.allCopies().first).copy
        XCTAssertEqual(copy.cardId, "sv03.5-026")
        let gone = try await queue.pickCard(itemId: id, cardId: "sv03.5-025", language: "de") // the item is gone
        XCTAssertNil(gone)
    }

    /// #141: the draft lives on the item, so a new screen (or a new launch) reads it back.
    func testTheDraftIsStoredOnTheItem_survivesSkip_andAPickInSearchSetsItsRank() async throws {
        let id = try await enqueueOne(checkVariant: true)
        let fresh = try await db.reviewItem(id)
        XCTAssertNil(fresh?.draftRank)

        let saved = try await queue.saveDraft(itemId: id, rank: 1, finish: .holo, edition: nil, condition: .poor, quantity: 4)
        XCTAssertTrue(saved)
        try await queue.skip(itemId: id)
        let entity = try await XCTUnwrapAsync(try await items().first).entity
        XCTAssertEqual(entity.draftRank, 1)
        XCTAssertEqual(entity.draftFinish, .holo)
        XCTAssertNil(entity.draftEdition)
        XCTAssertEqual(entity.draftCondition, .poor)
        XCTAssertEqual(entity.draftQuantity, 4)

        try await db.ensureCatalog([refCard("025")])
        try await queue.pickCard(itemId: id, cardId: "sv03.5-025", language: "de")
        let picked = try await XCTUnwrapAsync(try await db.reviewItem(id))
        XCTAssertEqual(picked.draftRank, ReviewQueueRepository.pickedRank)
        XCTAssertEqual(picked.draftFinish, .holo) // the other choices stay

        try await queue.confirm(itemId: id, rank: 3, finish: .holo, edition: .unlimited, condition: .poor, quantity: 4)
        let afterConfirm = try await queue.saveDraft(itemId: id, rank: 0, finish: nil, edition: nil, condition: nil, quantity: nil)
        XCTAssertFalse(afterConfirm) // the item is gone
    }

    func testConfirmOfAGoneItemOrUnknownCandidateAddsNothing() async throws {
        let id = try await enqueueOne()
        do {
            try await queue.confirm(itemId: id, rank: 7, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? ReviewQueueError, .unknownCandidate(itemId: id, rank: 7))
        }
        let waiting = try await count()
        XCTAssertEqual(waiting, 1)
        try await queue.discard(itemId: id)
        do {
            try await queue.confirm(itemId: id, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? ReviewQueueError, .itemGone(id))
        }
        do {
            try await queue.confirm(itemId: id, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 0)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? ReviewQueueError, .invalidQuantity(0))
        }
        let copies = try await db.allCopies()
        XCTAssertTrue(copies.isEmpty)
    }

    func testChosenVariantIsSavedOnThatCopyOnly() async throws {
        let firstId = try await scans.addFromScan(refCard("006"))
        let secondId = try await scans.addFromScan(refCard("006"))
        clock.advance(5)
        let changed = try await scans.setVariant(copyId: secondId, finish: .holo, edition: .firstEdition, condition: .lightlyPlayed)
        XCTAssertTrue(changed)
        let one = try await XCTUnwrapAsync(try await db.copy(firstId))
        let two = try await XCTUnwrapAsync(try await db.copy(secondId))
        XCTAssertEqual(one.finish, .normal)
        XCTAssertEqual(two.finish, .holo)
        XCTAssertEqual(two.edition, .firstEdition)
        XCTAssertEqual(two.condition, .lightlyPlayed)
        XCTAssertEqual(two.updatedAt, clock.now)
        try await scans.undo(copyId: secondId)
        let gone = try await scans.setVariant(copyId: secondId, finish: .holo, edition: .unlimited, condition: .nearMint)
        XCTAssertFalse(gone)
    }

    func testUndoOfAConfirmationRemovesItsCopyAndPutsTheItemBackInPlace() async throws {
        let handAdded = try await scans.addFromScan(refCard("025"))
        let firstItem = try await enqueueOne("001")
        clock.advance(1)
        let secondItem = try await enqueueOne("002")
        let crop = queue.cropFile(try await XCTUnwrapAsync(try await db.reviewItem(firstItem)))

        let confirmed = try await queue.confirm(itemId: firstItem, rank: 1, finish: .holo, edition: .unlimited, condition: .nearMint, quantity: 2)
        XCTAssertEqual(confirmed.cropJpeg, Data([9]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: crop.path))
        let both = try await db.allCopies()
        XCTAssertEqual(both.count, 2)

        let restored = try await queue.undoConfirm(confirmed)
        XCTAssertTrue(restored)
        // Back at the front, with both candidates and its crop; only the confirmed copy is gone.
        let queued = try await items()
        XCTAssertEqual(queued.map(\.entity.id), [firstItem, secondItem])
        XCTAssertEqual(queued.first?.candidates.map(\.rank), [0, 1])
        XCTAssertEqual(try Data(contentsOf: crop), Data([9]))
        let copies = try await db.allCopies()
        XCTAssertEqual(copies.map(\.copy.id), [handAdded])

        // A second Undo of the same confirmation changes nothing, and can't remove another copy.
        let again = try await queue.undoConfirm(confirmed)
        XCTAssertFalse(again)
        let waiting = try await count()
        XCTAssertEqual(waiting, 2)
        let stillThere = try await db.allCopies()
        XCTAssertEqual(stillThere.map(\.copy.id), [handAdded])

        // The restored item can be confirmed again.
        try await queue.confirm(itemId: firstItem, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1)
        let afterAll = try await count()
        XCTAssertEqual(afterAll, 1)
    }

    func testUndoOfAConfirmationWhoseCopyWasDeletedLeavesTheQueueAlone() async throws {
        let id = try await enqueueOne()
        let confirmed = try await queue.confirm(itemId: id, rank: 0, finish: .normal, edition: .unlimited, condition: .nearMint, quantity: 1)
        try await db.deleteCopy(confirmed.copyId)
        let restored = try await queue.undoConfirm(confirmed)
        XCTAssertFalse(restored)
        let waiting = try await count()
        XCTAssertEqual(waiting, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: queue.cropFile(confirmed.item).path))
    }

    func testSkipMovesTheItemToTheBackAndKeepsItCounted() async throws {
        let firstItem = try await enqueueOne("001")
        clock.advance(1)
        let secondItem = try await enqueueOne("002")
        let before = try await items()
        XCTAssertEqual(before.map(\.entity.id), [firstItem, secondItem])

        clock.advance(1)
        let skipped = try await queue.skip(itemId: firstItem)
        XCTAssertTrue(skipped)
        let after = try await items()
        XCTAssertEqual(after.map(\.entity.id), [secondItem, firstItem])
        // The badge counts every item the review screen can reach, skipped ones included.
        let waiting = try await count()
        XCTAssertEqual(waiting, after.count)
        XCTAssertEqual(after.first?.candidates.count, 2)
    }

    func testDiscardRemovesItemAndCrop() async throws {
        let id = try await enqueueOne(checkVariant: true)
        let item = try await XCTUnwrapAsync(try await items().first)
        XCTAssertTrue(item.entity.checkVariant)
        let discarded = try await queue.discard(itemId: id)
        XCTAssertTrue(discarded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.cropURL.path))
        let twice = try await queue.discard(itemId: id)
        XCTAssertFalse(twice)
        let waiting = try await count()
        XCTAssertEqual(waiting, 0)
    }
}
