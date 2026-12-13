// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `CollectionDetailViewModel` (Android `CollectionDetailViewModel` in `CollectionsViewModels.kt`) over the in-memory
/// store: All Cards and a custom collection, sorting, the value and its coverage, the cover, the weekly change, rename
/// and delete, scanning into the collection.
@MainActor
final class CollectionDetailViewModelTests: XCTestCase {
    private typealias Preview = PreviewCollectionDetail

    /// What the scan target closure and `openScan` were called with.
    @MainActor
    private final class Recorder {
        var chosen: [String?] = []
        var opened = 0
    }

    private func started(
        _ collectionId: Int64, store: PreviewCollectionDetailStore? = nil, prices: [CachedPriceEntity]? = nil,
        isPro: Bool = false, source: PriceSource = .tcgplayer,
        chooseScanTarget: @escaping @MainActor (CollectionEntity?) -> Void = { _ in }
    ) -> CollectionDetailViewModel {
        let model = CollectionDetailViewModel(
            services: Preview.services(store: store, prices: prices), collectionId: collectionId, isPro: isPro, source: source,
            chooseScanTarget: chooseScanTarget, clock: { Preview.today.startOfDayUTC.plus(hours: 12) }
        )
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

    /// Loaded and priced: the copies, and the price cache read.
    private func loaded(_ model: CollectionDetailViewModel) async {
        await waitUntil("loaded") { !model.state.loading && model.state.value?.pricedCopies ?? 0 > 0 }
    }

    // MARK: All cards

    func testAllCardsListsEveryCopyWithItsQuoteAndTheValueInTheMainMarket() async {
        let model = started(AppRoute.allCards)
        await loaded(model)
        let state = model.state
        XCTAssertNil(state.collection)
        XCTAssertFalse(state.missing)
        XCTAssertEqual(state.copies.count, 5)
        XCTAssertEqual(state.cardCount, 6)
        // Pikachu 0.67 + 2 × Pikachu ex 12.50 + Charizard 215.00. The German copy is quoted by Cardmarket (TCGplayer
        // has no German prices), in euros, so it stays out of the dollar total.
        XCTAssertEqual(state.value?.amountMinor, 67 + 2 * 1_250 + 21_500)
        XCTAssertEqual(state.value?.currency, "USD")
        XCTAssertEqual(state.value?.pricedCopies, 4)
        XCTAssertEqual(state.value?.unpricedCopies, 2)
        XCTAssertEqual(Set(state.quotes.keys), [1, 2, 3, 4])
        XCTAssertEqual(state.quotes[2]?.currency, "EUR")
        XCTAssertNil(state.cover)
        XCTAssertEqual(state.coverChoices, [])
    }

    func testValueSortPutsTheTotalsCurrencyFirstThenTheUnpricedOnes() async {
        let model = started(AppRoute.allCards)
        await loaded(model)
        XCTAssertEqual(model.state.sort, .value)
        XCTAssertEqual(model.state.copies.map(\.copy.id), [4, 3, 1, 2, 5])
    }

    func testNumberAndNewestSortsReorderTheList() async {
        let model = started(AppRoute.allCards)
        await loaded(model)
        model.setSort(.number)
        XCTAssertEqual(model.state.copies.map(\.copy.id), [2, 1, 5, 4, 3])
        model.setSort(.newest)
        XCTAssertEqual(model.state.copies.map(\.copy.id), [1, 2, 3, 4, 5])
        model.setSort(.value)
        XCTAssertEqual(model.state.copies.map(\.copy.id), [4, 3, 1, 2, 5])
    }

    func testTheMainMarketChangesTheQuotesAndTheTotal() async {
        let model = started(AppRoute.allCards, source: .cardmarket)
        await waitUntil("priced") { model.state.value?.pricedCopies ?? 0 > 0 }
        // Cardmarket prices Pikachu (reverse holo) and Glurak-ex; the others have no price there.
        XCTAssertEqual(model.state.value?.amountMinor, 61 + 787)
        XCTAssertEqual(model.state.value?.currency, "EUR")
        model.setSource(.tcgplayer)
        await waitUntil("tcgplayer") { model.state.value?.currency == "USD" }
        XCTAssertEqual(model.state.value?.amountMinor, 67 + 2 * 1_250 + 21_500)
    }

    func testWithoutAnyPriceTheValueIsZeroAndNothingIsQuoted() async {
        let model = started(AppRoute.allCards, prices: [])
        await waitUntil("loaded") { !model.state.loading }
        XCTAssertEqual(model.state.value?.amountMinor, 0)
        XCTAssertEqual(model.state.quotes.count, 0)
        XCTAssertTrue(model.weeklyChanges.isEmpty)
        // Still every copy, in list order.
        XCTAssertEqual(model.state.copies.map(\.copy.id), [1, 2, 3, 4, 5])
    }

    func testAnEmptyAllCardsListLoadsWithoutCopies() async {
        let model = started(AppRoute.allCards, store: Preview.store(copies: []))
        await waitUntil("loaded") { !model.state.loading }
        XCTAssertFalse(model.state.missing)
        XCTAssertEqual(model.state.copies, [])
        XCTAssertEqual(model.state.cardCount, 0)
    }

    // MARK: A custom collection

    func testACustomCollectionListsOnlyItsCopiesWithItsCoverAndChoices() async {
        let model = started(Preview.tradeBinderId)
        await loaded(model)
        let state = model.state
        XCTAssertEqual(state.collection?.name, "Trade binder")
        XCTAssertEqual(state.copies.map(\.copy.id), [1, 2])
        XCTAssertEqual(state.value?.amountMinor, 67)
        XCTAssertEqual(state.value?.pricedCopies, 1)
        XCTAssertEqual(state.value?.unpricedCopies, 1)
        // The automatic cover is the most valuable copy; the picker offers one card per print.
        XCTAssertEqual(state.cover?.copy.copy.id, 1)
        XCTAssertEqual(state.cover?.picked, false)
        XCTAssertEqual(state.automaticCover?.copy.id, 1)
        XCTAssertEqual(state.coverChoices.map(\.copy.id), [1, 2])
    }

    func testAPickedCoverWinsWhileItsCopyIsInTheBinder() async {
        let store = Preview.store(binders: [Preview.binder(Preview.tradeBinderId, "Trade binder", cover: "copy-2")])
        let model = started(Preview.tradeBinderId, store: store)
        await loaded(model)
        XCTAssertEqual(model.state.cover?.copy.copy.id, 2)
        XCTAssertEqual(model.state.cover?.picked, true)
        // The picker's Automatic choice still shows the most valuable card.
        XCTAssertEqual(model.state.automaticCover?.copy.id, 1)
    }

    func testAnEmptyCollectionHasNoCoverAndNoCopies() async {
        let model = started(Preview.emptyBinderId)
        await waitUntil("loaded") { !model.state.loading }
        XCTAssertEqual(model.state.collection?.name, "Grass deck")
        XCTAssertEqual(model.state.copies, [])
        XCTAssertNil(model.state.cover)
        XCTAssertNil(model.state.automaticCover)
    }

    func testAnUnknownCollectionIsMissing() async {
        let model = started(999)
        await waitUntil("loaded") { !model.state.loading }
        XCTAssertTrue(model.state.missing)
        XCTAssertNil(model.state.collection)
        XCTAssertEqual(model.state.copies, [])
    }

    func testWithoutAStoreTheScreenShowsItsNotOnThisDeviceState() async {
        let model = CollectionDetailViewModel(services: CollectionDetailServices(), collectionId: 7)
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
        await waitUntil("settled") { !model.state.loading }
        XCTAssertTrue(model.state.missing)
        let all = CollectionDetailViewModel(services: CollectionDetailServices(), collectionId: AppRoute.allCards)
        let allTask = Task { await all.run() }
        addTeardownBlock { allTask.cancel() }
        await waitUntil("settled") { !all.state.loading }
        XCTAssertFalse(all.state.missing)
    }

    func testTheOtherBindersNamesAreTheTakenOnes() async {
        let model = started(Preview.tradeBinderId)
        await waitUntil("names") { !model.otherBinderNames.isEmpty }
        // Not its own name; compared as `binderNameKey` does.
        XCTAssertEqual(model.otherBinderNames, ["grass deck"])
    }

    // MARK: Editing

    func testUpdateRenamesDescribesAndPicksTheCover() async {
        let model = started(Preview.tradeBinderId)
        await loaded(model)
        model.update(name: "  Showcase ", description: " My best ", coverCopyUuid: "copy-2")
        await waitUntil("renamed") { model.state.collection?.name == "Showcase" }
        XCTAssertEqual(model.state.collection?.description, "My best")
        XCTAssertEqual(model.state.collection?.coverCopyUuid, "copy-2")
        XCTAssertEqual(model.state.cover?.copy.copy.id, 2)
        XCTAssertEqual(model.state.cover?.picked, true)
    }

    func testDeleteRemovesTheCollectionAndLeavesItsCopiesInAllCards() async {
        let store = Preview.store()
        let binder = started(Preview.tradeBinderId, store: store)
        let all = started(AppRoute.allCards, store: store)
        await loaded(binder)
        await loaded(all)
        binder.delete()
        await waitUntil("deleted") { binder.state.missing }
        XCTAssertEqual(binder.state.copies, [])
        XCTAssertEqual(all.state.copies.count, 5)
    }

    // MARK: Scanning into the collection (#174)

    func testScanHereMakesACustomCollectionTheScanTargetBeforeOpeningScan() async {
        let recorder = Recorder()
        let model = started(Preview.tradeBinderId, chooseScanTarget: { recorder.chosen.append($0?.uuid) })
        await waitUntil("loaded") { model.state.collection != nil }
        model.scanHere { recorder.opened += 1 }
        XCTAssertEqual(recorder.chosen, ["binder-7"])
        XCTAssertEqual(recorder.opened, 1)
    }

    func testScanHereInAllCardsKeepsTheScanTarget() async {
        let recorder = Recorder()
        let model = started(AppRoute.allCards, chooseScanTarget: { recorder.chosen.append($0?.uuid) })
        await waitUntil("loaded") { !model.state.loading }
        model.scanHere { recorder.opened += 1 }
        XCTAssertEqual(recorder.chosen, [])
        XCTAssertEqual(recorder.opened, 1)
    }

    // MARK: Weekly change (#173, #186)

    func testWithoutProEachPricedCopyShowsOnlyItsDirection() async {
        let model = started(AppRoute.allCards)
        await waitUntil("directions") { model.weeklyChanges.count == 4 }
        XCTAssertEqual(model.weeklyChanges[1]?.direction, .up)
        XCTAssertEqual(model.weeklyChanges[2]?.direction, .down)
        XCTAssertEqual(model.weeklyChanges[3]?.direction, .flat)
        XCTAssertEqual(model.weeklyChanges[4]?.direction, .up)
        // No amounts without Pro, and nothing for the copy without a price.
        XCTAssertTrue(model.weeklyChanges.values.allSatisfy { $0 is WeeklyDirection })
        XCTAssertNil(model.weeklyChanges[5])
    }

    func testWithProTheAmountsComeFromTheHistory() async throws {
        let model = started(AppRoute.allCards, isPro: true)
        await waitUntil("changes") { !model.weeklyChanges.isEmpty }
        let pikachu = try XCTUnwrap(model.weeklyChanges[1] as? WeeklyChange)
        XCTAssertEqual(pikachu.startMinor, 60)
        XCTAssertEqual(pikachu.endMinor, 67)
        XCTAssertEqual(pikachu.currency, "USD")
        XCTAssertEqual(pikachu.direction, .up)
        XCTAssertEqual(model.weeklyChanges[3]?.direction, .flat)
    }

    func testTurningProOffFallsBackToTheDirection() async {
        let model = started(AppRoute.allCards, isPro: true)
        await waitUntil("amounts") { model.weeklyChanges[1] is WeeklyChange }
        model.setPro(false)
        await waitUntil("directions") { model.weeklyChanges[1] is WeeklyDirection }
        XCTAssertEqual(model.weeklyChanges[1]?.direction, .up)
    }

    // MARK: Photos

    func testThePhotoPreferenceFollowsTheSetting() async {
        let model = started(AppRoute.allCards)
        XCTAssertFalse(model.state.photos.preferOwn)
        model.setPreferOwnPhotos(true)
        XCTAssertTrue(model.state.photos.preferOwn)
    }
}
