// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `data/collections/CollectionRepositoryTest.kt` against `GRDBCollectionStore`.
final class CollectionStoreTests: XCTestCase {
    private var db: AppDatabase!
    private var store: GRDBCollectionStore!
    private let clock = TestClock()

    override func setUp() async throws {
        db = try inMemoryDatabase()
        store = GRDBCollectionStore(database: db, clock: clock.function)
        try await db.seedCatalog()
    }

    private func copy(_ cardId: String, _ language: String, quantity: Int = 1) -> OwnedCopyEntity {
        OwnedCopyEntity(cardId: cardId, cardLanguage: language, quantity: quantity, createdAt: .epoch)
    }

    private func byId(_ id: Int64) async throws -> OwnedCopyEntity {
        try await db.read { try CopyDao($0).byId(id) }!
    }

    func testSaveCopy_stampsCreatedAndUpdatedAt_andEditsBumpOnlyUpdatedAt() async throws {
        let id = try await store.saveCopy(copy("sv03.5-006", "de"), collectionIds: [])
        let created = try await byId(id)
        XCTAssertEqual(created.createdAt, clock.now)
        XCTAssertEqual(created.updatedAt, clock.now)

        clock.advance(seconds: 60)
        var edit = created
        edit.quantity = 3
        try await store.saveCopy(edit, collectionIds: [])

        let edited = try await byId(id)
        XCTAssertEqual(edited.quantity, 3)
        XCTAssertEqual(edited.createdAt, created.createdAt)
        XCTAssertEqual(edited.updatedAt, clock.now)
        XCTAssertEqual(edited.uuid, created.uuid)
    }

    func testSaveCopy_keepsACopyEitherRawOrGraded() async throws {
        var slab = copy("sv03.5-006", "en", quantity: 0)
        slab.grader = .psa
        slab.grade = " 9 "
        slab.condition = .lightlyPlayed
        let id = try await store.saveCopy(slab, collectionIds: [])
        let graded = try await byId(id)
        XCTAssertNil(graded.condition)
        XCTAssertEqual(graded.grade, "9")
        XCTAssertEqual(graded.quantity, 1)

        var raw = graded
        raw.grader = nil
        raw.condition = .nearMint
        try await store.saveCopy(raw, collectionIds: [])
        let stored = try await byId(id)
        XCTAssertNil(stored.grade)
        XCTAssertEqual(stored.condition, .nearMint)
    }

    func testSaveCopy_leavesOutACollectionDeletedWhileTheSheetWasOpen() async throws {
        let binder = try await store.createCollection(name: "Trade binder", description: nil)
        let gone = try await store.createCollection(name: "Gone", description: nil)
        try await store.deleteCollection(id: gone)
        let id = try await store.saveCopy(copy("sv03.5-001", "en"), collectionIds: [binder, gone])
        let ids = try await first(store.observeCollectionIdsOf(copyId: id))
        XCTAssertEqual(ids, [binder])
    }

    func testSaveCopy_putsTheCopyIntoExactlyTheChosenCollections() async throws {
        let binder = try await store.createCollection(name: "Trade binder", description: nil)
        let wishlist = try await store.createCollection(name: " Wishlist ", description: "  ")
        let id = try await store.saveCopy(copy("sv03.5-001", "en", quantity: 2), collectionIds: [binder, wishlist])

        let ids = try await first(store.observeCollectionIdsOf(copyId: id))
        XCTAssertEqual(ids, [binder, wishlist])
        let memberships = try await first(store.observeMemberships())
        XCTAssertEqual(memberships, [id: ["Trade binder", "Wishlist"]])

        try await store.saveCopy(try await byId(id), collectionIds: [wishlist])
        let after = try await first(store.observeCollectionIdsOf(copyId: id))
        XCTAssertEqual(after, [wishlist])

        let summaries = try await first(store.observeCustomCollections())
        XCTAssertEqual(summaries.map(\.name), ["Trade binder", "Wishlist"])
        XCTAssertEqual(summaries.map(\.cards), [0, 2])
        XCTAssertNil(summaries.first { $0.name == "Wishlist" }?.description)

        let copyIds = try await first(store.observeCollectionCopyIds())
        XCTAssertEqual(copyIds, [wishlist: [id]])
    }

    func testDeleteCollection_keepsItsCopiesInAllCards() async throws {
        let binder = try await store.createCollection(name: "Binder", description: nil)
        try await store.saveCopy(copy("sv03.5-001", "en"), collectionIds: [binder])

        try await store.deleteCollection(id: binder)

        let all = try await first(store.observeAllCopies())
        XCTAssertEqual(all.count, 1)
        let custom = try await first(store.observeCustomCollections())
        XCTAssertTrue(custom.isEmpty)
    }

    func testDeleteCollection_refusesAutomaticCollections() async throws {
        let row = CollectionEntity(name: "All cards", kind: .all, updatedAt: .epoch)
        let id = try await db.write { try CollectionDao($0).insert(row) }
        do {
            try await store.deleteCollection(id: id)
            XCTFail("An automatic collection was deleted")
        } catch {
            XCTAssertEqual("\(error)", "Only custom collections can be deleted")
        }
    }

    func testUpdateCollection_renamesSetsTheCoverAndBumpsUpdatedAt() async throws {
        let id = try await store.createCollection(name: "Binder", description: nil)
        let created = try await first(store.observeCollection(id: id))!
        clock.advance(seconds: 60)
        try await store.updateCollection(id: id, name: " Trades ", description: " Doubles ", coverCopyUuid: "u-1")
        let updated = try await first(store.observeCollection(id: id))!
        XCTAssertEqual(updated.name, "Trades")
        XCTAssertEqual(updated.description, "Doubles")
        XCTAssertEqual(updated.coverCopyUuid, "u-1")
        XCTAssertEqual(updated.updatedAt, clock.now)
        XCTAssertEqual(updated.uuid, created.uuid)
        let byUuid = try await store.collection(uuid: created.uuid)
        XCTAssertEqual(byUuid, updated)
        let observedByUuid = try await first(store.observeCollection(uuid: created.uuid))
        XCTAssertEqual(observedByUuid, updated)
    }

    func testSetCompletion_withoutFilterCoversEveryOwnedLanguage_JpSetsSeparate() async throws {
        try await store.saveCopy(copy("sv03.5-006", "en"), collectionIds: [])
        try await store.saveCopy(copy("sv03.5-006", "de"), collectionIds: [])
        try await store.saveCopy(copy("sv03.5-025", "de"), collectionIds: [])
        try await store.saveCopy(copy("SV2a-006", "ja"), collectionIds: [])

        let all = try await first(store.observeSetCompletion(languages: nil))
        XCTAssertEqual(all.map(\.setId), ["sv03.5", "SV2a"])
        XCTAssertEqual(all.map(\.ownedNumbers), [2, 1])
        XCTAssertEqual(all.first?.printedTotal, 165)

        let english = try await first(store.observeSetCompletion(languages: ["en"]))
        XCTAssertEqual(english.map(\.setId), ["sv03.5"])
        XCTAssertEqual(english.map(\.ownedNumbers), [1])
        let languages = try await first(store.observeOwnedLanguages())
        XCTAssertEqual(languages, ["de", "en", "ja"])

        // Same answer as the core rule over the same copies.
        let copies = try await first(store.observeAllCopies())
        XCTAssertEqual(all, CollectionRules.setCompletion(copies, languages: nil))
        XCTAssertEqual(english, CollectionRules.setCompletion(copies, languages: ["en"]))
    }

    func testSetDetail_showsEverySlotAndCountsOwnedNumbersInTheFilter() async throws {
        try await store.saveCopy(copy("sv03.5-006", "de"), collectionIds: [])
        try await store.saveCopy(copy("sv03.5-180", "en"), collectionIds: []) // secret rare above the printed total

        let all = try await first(store.observeSetDetail(setId: "sv03.5", languages: nil))!
        XCTAssertEqual(all.slots.count, 166)
        XCTAssertEqual(all.ownedNumbers, 2)
        XCTAssertEqual(all.languages, ["de", "en"])
        XCTAssertEqual(all.slots.last?.localId, "180")

        let english = try await first(store.observeSetDetail(setId: "sv03.5", languages: ["en"]))!
        XCTAssertEqual(english.ownedNumbers, 1)

        let unknown = try await first(store.observeSetDetail(setId: "unknown", languages: nil))
        XCTAssertNil(unknown)
    }

    /// Kotlin `cardDetail_picksTheRequestedPrint_andListsCopiesInEveryLanguage`, through the streams the card detail
    /// screen combines and the core rule that picks the print.
    func testCardDetail_picksTheRequestedPrint_andListsCopiesInEveryLanguage() async throws {
        try await store.saveCopy(copy("sv03.5-006", "de"), collectionIds: [])
        try await store.saveCopy(copy("sv03.5-006", "en", quantity: 2), collectionIds: [])

        let prints = try await first(store.observePrints(cardId: "sv03.5-006"))
        let copies = try await first(store.observeCopiesOfCard(cardId: "sv03.5-006"))
        XCTAssertEqual(prints.map(\.language), ["de", "en"])
        XCTAssertEqual(copies.reduce(0) { $0 + $1.copy.quantity }, 3)
        XCTAssertEqual(CollectionRules.cardDetailPrint(language: "de", prints: prints, copies: copies)?.language, "de")
        XCTAssertEqual(copies.first?.set.name, "151")
        // A language the catalog lacks falls back to a print it has.
        XCTAssertEqual(CollectionRules.cardDetailPrint(language: "fr", prints: prints, copies: copies)?.language, "de")
        let none = try await first(store.observePrints(cardId: "nope"))
        XCTAssertTrue(none.isEmpty)
    }

    func testDeleteCopy_removesIt_andItsPhoto() async throws {
        let images = RecordingImages()
        store = GRDBCollectionStore(database: db, images: images, clock: clock.function)
        let id = try await store.saveCopy(copy("sv03.5-001", "en"), collectionIds: [])
        let uuid = try await byId(id).uuid

        try await store.deleteCopy(id: id)

        let all = try await first(store.observeAllCopies())
        XCTAssertTrue(all.isEmpty)
        let deleted = await images.deleted
        XCTAssertEqual(deleted, [uuid])
        let empty = try await store.isCollectionEmpty()
        XCTAssertTrue(empty)
    }

    /// #134: a wanted card is no copy, so it counts nowhere; a copy of that print later marks it found.
    func testWishlist_addsNoCopies_countsOnlyStillWantedPrints_andFindsAnAddedCopy() async throws {
        let wanted025 = CardKey(id: "sv03.5-025", language: "de")
        let wanted006 = CardKey(id: "sv03.5-006", language: "en")
        try await store.addToWishlist(wanted025)
        try await store.addToWishlist(wanted025) // once per print
        try await store.addToWishlist(wanted006)

        let copies = try await first(store.observeAllCopies())
        XCTAssertTrue(copies.isEmpty)
        let completion = try await first(store.observeSetCompletion(languages: nil))
        XCTAssertTrue(completion.isEmpty)
        let filtered = try await first(store.observeSetCompletion(languages: ["de", "en"]))
        XCTAssertTrue(filtered.isEmpty)
        let isWanted = try await first(store.observeWanted(wanted025))
        XCTAssertTrue(isWanted)
        let otherPrint = try await first(store.observeWanted(CardKey(id: "sv03.5-025", language: "en")))
        XCTAssertFalse(otherPrint)
        let count = try await first(store.observeWishlistCount())
        XCTAssertEqual(count, 2)
        let open = try await store.isOpenWish(wanted006)
        XCTAssertTrue(open)

        try await store.saveCopy(copy("sv03.5-006", "en"), collectionIds: [])
        let list = try await first(store.observeWishlist())
        XCTAssertEqual(list.map(\.card.id), ["sv03.5-025", "sv03.5-006"])
        XCTAssertEqual(list.map(\.owned), [0, 1])
        XCTAssertEqual(list, WishlistRules.ordered(list))
        let countAfter = try await first(store.observeWishlistCount())
        XCTAssertEqual(countAfter, 1)
        let found = try await store.isOpenWish(wanted006)
        XCTAssertFalse(found)
        // The completion counts the copy, not the wanted 025.
        let afterCopy = try await first(store.observeSetCompletion(languages: nil))
        XCTAssertEqual(afterCopy.map(\.ownedNumbers), [1])

        try await store.removeFromWishlist(wanted025)
        let remaining = try await first(store.observeWishlist())
        XCTAssertEqual(remaining.map(\.card.id), ["sv03.5-006"])
        let zero = try await first(store.observeWishlistCount())
        XCTAssertEqual(zero, 0)
    }
}

/// An `ImageCache` that only records deleted photos.
actor RecordingImages: ImageCache {
    private(set) var deleted: [String] = []

    func cardImage(url: String) async throws -> Data { Data() }
    func cachedCardImage(url: String) async -> Data? { nil }
    nonisolated func observeCopiesWithPhoto() -> AsyncStream<Set<String>> { AsyncStream { $0.finish() } }
    func scan(copyUuid: String) async -> Data? { nil }
    func saveScan(copyUuid: String, jpeg: Data) async throws {}
    func deleteScan(copyUuid: String) async throws { deleted.append(copyUuid) }
}
