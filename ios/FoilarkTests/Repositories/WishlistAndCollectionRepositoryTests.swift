// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The wishlist part of android `CollectionRepositoryTest` (#134) against `WishlistRepository`, and the collection calls
/// beyond `CollectionStore` (card detail, membership edits) against `CollectionRepository`. The `CollectionStore` half
/// is covered by `CollectionStoreTests`.
final class WishlistAndCollectionRepositoryTests: XCTestCase {
    private var db: AppDatabase!
    private var wishlist: WishlistRepository!
    private var collections: CollectionRepository!
    private let clock = TestClock()

    override func setUp() async throws {
        db = try inMemoryDatabase()
        try await db.seedCatalog()
        wishlist = WishlistRepository(database: db, clock: clock.function)
        collections = CollectionRepository(database: db, clock: clock.function)
    }

    private func copy(_ cardId: String, _ language: String, quantity: Int = 1) -> OwnedCopyEntity {
        OwnedCopyEntity(cardId: cardId, cardLanguage: language, quantity: quantity, createdAt: .epoch)
    }

    private let de025 = CardKey(id: "sv03.5-025", language: "de")
    private let en006 = CardKey(id: "sv03.5-006", language: "en")

    /// #134: a wanted card is no copy, so it counts nowhere; a copy of that print later marks it found.
    func testWishlist_addsNoCopies_countsOnlyStillWantedPrints_andFindsAnAddedCopy() async throws {
        try await wishlist.add(de025)
        try await wishlist.add(de025) // once per print
        try await wishlist.add(en006)

        let copies = try await first(collections.observeAllCopies())
        XCTAssertTrue(copies.isEmpty)
        let wanted = try await first(wishlist.observeWanted(de025))
        XCTAssertTrue(wanted)
        let otherPrint = try await first(wishlist.observeWanted(CardKey(id: "sv03.5-025", language: "en")))
        XCTAssertFalse(otherPrint)
        let open = try await first(wishlist.observeOpenCount())
        XCTAssertEqual(open, 2)
        let openWish = try await wishlist.isOpenWish(en006)
        XCTAssertTrue(openWish)

        try await collections.saveCopy(copy("sv03.5-006", "en"), collectionIds: [])
        let list = try await first(wishlist.observeWishlist())
        XCTAssertEqual(list.map { "\($0.card.id):\($0.owned)" }, ["sv03.5-025:0", "sv03.5-006:1"])
        let openAfter = try await first(wishlist.observeOpenCount())
        XCTAssertEqual(openAfter, 1)
        let foundNow = try await wishlist.isOpenWish(en006)
        XCTAssertFalse(foundNow, "owned: a new copy is no longer a find")

        try await wishlist.remove(de025)
        let rest = try await first(wishlist.observeWishlist())
        XCTAssertEqual(rest.map(\.card.id), ["sv03.5-006"])
        let none = try await first(wishlist.observeOpenCount())
        XCTAssertEqual(none, 0)
    }

    func testToggleAddsAndRemovesAPrint() async throws {
        let on = try await wishlist.toggle(de025)
        XCTAssertTrue(on)
        let isWanted = try await wishlist.isWanted(de025)
        XCTAssertTrue(isWanted)
        let off = try await wishlist.toggle(de025)
        XCTAssertFalse(off)
        let list = try await first(wishlist.observeWishlist())
        XCTAssertTrue(list.isEmpty)
    }

    func testCardDetail_picksTheRequestedPrint_andListsCopiesInEveryLanguage() async throws {
        try await collections.saveCopy(copy("sv03.5-006", "de"), collectionIds: [])
        try await collections.saveCopy(copy("sv03.5-006", "en", quantity: 2), collectionIds: [])

        let german = try await XCTUnwrapAsync(try await first(collections.observeCardDetail(cardId: "sv03.5-006", language: "de")))
        XCTAssertEqual(german.card.language, "de")
        XCTAssertEqual(german.set?.name, "151")
        XCTAssertEqual(german.prints.map(\.language), ["de", "en"])
        XCTAssertEqual(german.copies.reduce(0) { $0 + $1.copy.quantity }, 3)

        // A language the catalog lacks falls back to a print it has.
        let french = try await first(collections.observeCardDetail(cardId: "sv03.5-006", language: "fr"))
        XCTAssertEqual(french?.card.language, "de")
        let unknown = try await first(collections.observeCardDetail(cardId: "nope", language: "en"))
        XCTAssertNil(unknown)
    }

    func testCopiesAreAddedMovedAndRemovedBetweenCustomCollections() async throws {
        let binder = try await collections.createCollection(name: "Binder", description: nil)
        let trade = try await collections.createCollection(name: "Trade", description: nil)
        let a = try await collections.saveCopy(copy("sv03.5-001", "en"), collectionIds: [])
        let b = try await collections.saveCopy(copy("sv03.5-006", "en"), collectionIds: [binder])

        clock.advance(seconds: 60)
        try await collections.addCopies([a, b], toCollection: binder)
        var byCollection = try await first(collections.observeCollectionCopyIds())
        XCTAssertEqual(byCollection[binder], [a, b], "a copy already in it stays once")
        let touched = try await first(collections.observeCollection(id: binder))
        XCTAssertEqual(touched?.updatedAt, clock.now)

        try await collections.moveCopies([a], from: binder, to: trade)
        byCollection = try await first(collections.observeCollectionCopyIds())
        XCTAssertEqual(byCollection[binder], [b])
        XCTAssertEqual(byCollection[trade], [a])

        try await collections.removeCopies([b], fromCollection: binder)
        byCollection = try await first(collections.observeCollectionCopyIds())
        XCTAssertNil(byCollection[binder])
        let all = try await first(collections.observeAllCopies())
        XCTAssertEqual(all.count, 2, "removed from a collection, still in All Cards")
    }

    func testAMoveIntoACollectionThatIsGoneKeepsTheCopyWhereItWas() async throws {
        let binder = try await collections.createCollection(name: "Binder", description: nil)
        let a = try await collections.saveCopy(copy("sv03.5-001", "en"), collectionIds: [binder])
        try await collections.moveCopies([a], from: binder, to: 4711)
        try await collections.addCopies([a], toCollection: 4711)
        let byCollection = try await first(collections.observeCollectionCopyIds())
        XCTAssertEqual(byCollection, [binder: [a]])
    }

    /// `AppContainer.searchSource` finds the store through the collections slot.
    func testTheRepositoryIsTheCollectionStore() {
        let service: any CollectionsService = collections
        XCTAssertNotNil(service as? any CollectionStore)
    }
}
