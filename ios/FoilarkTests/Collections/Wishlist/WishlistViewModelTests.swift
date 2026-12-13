// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `WishlistViewModel` (Android `WishlistViewModel` in `WishlistScreen.kt`) over the in-memory store: the order, the
/// "found" rule once a copy is added, removing an entry, and the empty list.
@MainActor
final class WishlistViewModelTests: XCTestCase {
    private func started(_ store: (any WishlistStore)?) -> WishlistViewModel {
        let model = WishlistViewModel(store: store)
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
        return model
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now > deadline {
                XCTFail("timed out waiting until \(what)")
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func names(_ model: WishlistViewModel) -> [String] {
        model.entries?.map(\.card.name) ?? []
    }

    func testTheListIsNilWhileItLoads() {
        let model = WishlistViewModel(store: PreviewWishlist.store())
        XCTAssertNil(model.entries)
    }

    func testStillWantedPrintsComeFirstThenTheFoundOnesNewestFirstWithinEach() async {
        let model = started(PreviewWishlist.store())
        await waitUntil("loaded") { model.entries != nil }
        // Venusaur ex (1 day old) and Charizard (4) are still wanted; Glurak-ex (2) and Pikachu ex (3) are owned.
        XCTAssertEqual(names(model), ["Venusaur ex", "Charizard", "Glurak-ex", "Pikachu ex"])
        XCTAssertEqual(model.entries?.map(\.found), [false, false, true, true])
        XCTAssertEqual(model.entries?.map(\.owned), [0, 0, 1, 2])
    }

    func testAddingACopyOfAWantedPrintMakesItFoundAndKeepsItListed() async {
        let store = PreviewWishlist.store()
        let model = started(store)
        await waitUntil("loaded") { model.entries != nil }
        store.addCopy(of: PreviewWishlist.venusaur.key)
        await waitUntil("found") { model.entries?.first { $0.card.name == "Venusaur ex" }?.found == true }
        // It moves behind the still wanted one, newest first among the found.
        XCTAssertEqual(names(model), ["Charizard", "Venusaur ex", "Glurak-ex", "Pikachu ex"])
        XCTAssertEqual(model.entries?.count, 4)
    }

    func testAnotherLanguagesCopyDoesNotFindThePrint() async {
        let store = PreviewWishlist.store()
        let model = started(store)
        await waitUntil("loaded") { model.entries != nil }
        // Wanted is a print (card and language): a German Venusaur is not the English one.
        store.addCopy(of: CardKey(id: PreviewWishlist.venusaur.id, language: "de"))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.entries?.first { $0.card.name == "Venusaur ex" }?.found, false)
    }

    func testRemoveTakesOnlyTheEntryOffTheList() async throws {
        let store = PreviewWishlist.store()
        let model = started(store)
        await waitUntil("loaded") { model.entries != nil }
        model.remove(try XCTUnwrap(model.entries?.first { $0.card.name == "Pikachu ex" }))
        await waitUntil("removed") { model.entries?.count == 3 }
        XCTAssertEqual(names(model), ["Venusaur ex", "Charizard", "Glurak-ex"])
        // The copies the user owns stay: removing is not deleting.
        XCTAssertEqual(store.content.value.owned[PreviewWishlist.pikachuEx.key], 2)
    }

    func testRemovingTheStillWantedPrintLeavesTheFoundOnes() async throws {
        let model = started(PreviewWishlist.store())
        await waitUntil("loaded") { model.entries != nil }
        model.remove(try XCTUnwrap(model.entries?.first))
        await waitUntil("removed") { model.entries?.count == 3 }
        XCTAssertEqual(names(model), ["Charizard", "Glurak-ex", "Pikachu ex"])
    }

    func testAPrintPutOnTheListAppearsAmongTheStillWantedOnesFirst() async {
        let store = PreviewWishlist.store()
        let model = started(store)
        await waitUntil("loaded") { model.entries != nil }
        let now = PreviewPrices.today.startOfDayUTC.plus(hours: 12)
        store.want(PreviewWishlist.charizardEx.key, at: now)
        await waitUntil("added") { model.entries?.count == 5 }
        XCTAssertEqual(names(model), ["Charizard ex", "Venusaur ex", "Charizard", "Glurak-ex", "Pikachu ex"])
        // A print that is on the list already changes nothing (unique index, insert IGNORE).
        store.want(PreviewWishlist.charizardEx.key, at: now.plus(hours: 1))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.entries?.count, 5)
    }

    func testAnEmptyListLoadsAsEmptyNotNil() async {
        let model = started(PreviewWishlist.store(empty: true))
        await waitUntil("loaded") { model.entries != nil }
        XCTAssertEqual(model.entries?.count, 0)
    }

    func testWithoutAStoreTheListIsEmpty() async {
        let model = started(nil)
        await waitUntil("loaded") { model.entries != nil }
        XCTAssertEqual(model.entries?.count, 0)
        // Removing has nothing to talk to and does not crash.
        model.remove(WantedWithCard(
            wanted: PreviewWishlist.entry(1, PreviewWishlist.venusaur, ageDays: 0), card: PreviewWishlist.venusaur,
            set: PreviewWishlist.set151, owned: 0
        ))
    }

    // MARK: Texts

    func testTheSecondLineNamesSetLanguageAndFound() {
        let found = WantedWithCard(
            wanted: PreviewWishlist.entry(2, PreviewWishlist.glurak, ageDays: 2), card: PreviewWishlist.glurak,
            set: PreviewWishlist.set151, owned: 1
        )
        let open = WantedWithCard(
            wanted: PreviewWishlist.entry(1, PreviewWishlist.venusaur, ageDays: 1), card: PreviewWishlist.venusaur,
            set: PreviewWishlist.set151, owned: 0
        )
        XCTAssertEqual(CollectionDetail.Labels.wantedDetails(open), "151, \(SearchLabels.languageName("en"))")
        XCTAssertEqual(CollectionDetail.Labels.wantedDetails(found), "151, \(SearchLabels.languageName("de")), You own it now")
        XCTAssertEqual(CollectionDetail.Labels.wantedRemoveDescription(open), "Remove Venusaur ex from the wishlist")
    }

    func testEveryKeyOfTheScreenIsInTheCatalog() {
        let keys = ["wishlist_title", "wishlist_empty", "wishlist_hint", "wishlist_find", "wishlist_found", "wishlist_remove_short",
                    "wishlist_remove_description", "collections_open_card"]
        for key in keys {
            XCTAssertNotEqual(NSLocalizedString(key, value: "MISSING", comment: ""), "MISSING", "\(key) is not in Localizable.xcstrings")
        }
        XCTAssertEqual(PriceLabels.string("wishlist_empty"), "Nothing on your wishlist yet. Find a card you want and tap Add to wishlist.")
        XCTAssertEqual(PriceLabels.string("wishlist_hint"), "Wanted cards don't count as owned, in set completion or in the value.")
        XCTAssertEqual(PriceLabels.string("wishlist_remove_short"), "Remove")
    }
}
