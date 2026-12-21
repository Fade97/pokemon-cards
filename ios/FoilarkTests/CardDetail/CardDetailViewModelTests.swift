// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `CardDetailViewModel` (Android `CardDetailViewModel` in `CollectionsViewModels.kt`) over the in-memory stores.
@MainActor
final class CardDetailViewModelTests: XCTestCase {
    private func started(
        _ services: CardDetailServices, language: String = "en", isPro: Bool = false, source: PriceSource = .tcgplayer
    ) -> CardDetailViewModel {
        let model = CardDetailViewModel(
            services: services, cardId: PreviewCardDetail.cardId, language: language, isPro: isPro, source: source,
            clock: { PreviewPrices.today.startOfDayUTC.plus(hours: 12) }
        )
        run(model)
        return model
    }

    /// Runs the model as the screen's `.task` does, until the test ends.
    private func run(_ model: CardDetailViewModel) {
        let task = Task { await model.run() }
        addTeardownBlock { task.cancel() }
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

    // MARK: Card

    func testLoadsTheRequestedPrintWithItsSetCopiesAndMemberships() async {
        let model = started(PreviewCardDetail.services())
        await waitUntil("loaded") { model.state.detail != nil && !model.state.memberships.isEmpty }
        let detail = model.state.detail!
        XCTAssertFalse(model.state.loading)
        XCTAssertEqual(detail.card.name, "Venusaur ex")
        XCTAssertEqual(detail.set?.name, "151")
        XCTAssertEqual(detail.copies.count, 3)
        XCTAssertEqual(detail.prints.map(\.language), ["en", "de"])
        XCTAssertEqual(model.state.memberships[2], ["Trade binder"])
        XCTAssertEqual(model.state.collections.map(\.name), ["Trade binder", "Grass deck"])
        XCTAssertTrue(detail.pricedPrinting == (.holo, .unlimited))
    }

    func testAnotherLanguageOpensThatPrint() async {
        let model = started(PreviewCardDetail.services(), language: "de")
        await waitUntil("loaded") { model.state.detail != nil }
        XCTAssertEqual(model.state.detail?.card.name, "Bisaflor-ex")
        XCTAssertTrue(model.state.detail!.ownedHereAndElsewhere == (1, 2))
    }

    func testAnUnknownCardStopsLoadingWithoutADetail() async {
        let model = CardDetailViewModel(services: PreviewCardDetail.services(), cardId: "nope-1", language: "en")
        run(model)
        await waitUntil("loaded") { !model.state.loading }
        XCTAssertNil(model.state.detail)
    }

    func testWithoutServicesTheScreenShowsItsOfflineStates() async {
        let model = started(CardDetailServices())
        await waitUntil("settled") { !model.state.loading }
        XCTAssertNil(model.state.detail)
        XCTAssertEqual(model.state.priceLoad, .failed)
        XCTAssertNil(model.alerts)
    }

    // MARK: Prices

    func testPricesAreRefreshedOnceAndFollowTheCache() async {
        let services = PreviewCardDetail.services()
        let model = started(services)
        await waitUntil("refreshed") { model.state.priceLoad == .done && !model.state.prices.isEmpty }
        XCTAssertEqual((services.prices as? PreviewPriceRepository)?.refreshes, [[PreviewCardDetail.cardId]])
        XCTAssertEqual(model.alertQuotes.map(\.source), [.tcgplayer, .cardmarket])
        XCTAssertEqual(model.alertQuotes.first?.amountMinor, 96)
    }

    func testAFailedRefreshCanBeRetriedButNotWhileOneRuns() async {
        let services = PreviewCardDetail.services(prices: false, refresh: .failed(cards: 0, reason: "offline"))
        let model = started(services)
        await waitUntil("failed") { model.state.priceLoad == .failed }
        model.retryPrices()
        XCTAssertEqual(model.state.priceLoad, .loading)
        model.retryPrices()
        await waitUntil("failed again") { model.state.priceLoad == .failed }
        XCTAssertEqual((services.prices as? PreviewPriceRepository)?.refreshes.count, 2)
    }

    func testTheMainMarketFollowsTheSetting() async {
        let model = started(PreviewCardDetail.services(), source: .tcgplayer)
        await waitUntil("prices") { !model.state.prices.isEmpty && model.state.detail != nil }
        model.setSource(.cardmarket)
        XCTAssertEqual(model.alertQuotes.map(\.source), [.cardmarket, .tcgplayer])
    }

    // MARK: Wishlist

    func testTheWishlistToggleFollowsTheStore() async {
        let model = started(PreviewCardDetail.services(owned: false))
        await waitUntil("loaded") { model.state.detail != nil }
        XCTAssertFalse(model.wanted)
        model.setWanted(true)
        await waitUntil("wanted") { model.wanted }
        model.setWanted(false)
        await waitUntil("not wanted") { !model.wanted }
    }

    // MARK: Pro

    func testWithoutProThereIsNoHistoryAndNoAlerts() async {
        let services = PreviewCardDetail.services()
        let model = started(services, isPro: false)
        await waitUntil("loaded") { model.state.detail != nil }
        XCTAssertNil(model.history)
        XCTAssertNil(model.alerts)
        XCTAssertEqual((services.history as? PreviewPriceHistoryRepository)?.refreshes, [])
    }

    func testProChartsThePricedPrintingOverTheRange() async throws {
        let model = started(PreviewCardDetail.services(), isPro: true, source: .tcgplayer)
        await waitUntil("history") { (model.history?.points.count ?? 0) > 2 && model.history?.status == .ready }
        let history = try XCTUnwrap(model.history)
        XCTAssertEqual(history.range, .quarter)
        XCTAssertEqual(history.currency, "USD")
        XCTAssertGreaterThanOrEqual(history.points.first!.date, PreviewPrices.today.minus(days: 90))
        XCTAssertEqual(history.points.last?.date, PreviewPrices.today)

        model.setHistoryRange(.month)
        await waitUntil("month") { model.history?.range == .month && model.history?.status == .ready }
        XCTAssertGreaterThanOrEqual(model.history!.points.first!.date, PreviewPrices.today.minus(days: 30))
    }

    func testAPrintTcgplayerDoesNotPriceIsChartedOnCardmarket() async {
        let model = started(PreviewCardDetail.services(), language: "de", isPro: true, source: .tcgplayer)
        await waitUntil("history") { (model.history?.points.count ?? 0) > 2 }
        XCTAssertEqual(model.history?.currency, "EUR")
    }

    func testTurningProOnAndOffShowsAndHidesTheAlerts() async {
        let model = started(PreviewCardDetail.services(), isPro: false)
        await waitUntil("loaded") { model.state.detail != nil }
        model.setPro(true)
        await waitUntil("alerts") { model.alerts?.count == 2 }
        XCTAssertNotNil(model.history)
        model.setPro(false)
        XCTAssertNil(model.alerts)
        XCTAssertNil(model.history)
    }

    func testAlertsOfOtherCardsAreNotShown() async {
        var others = PreviewPrices.alerts(cardId: "base1-4", language: "en")
        others[0].uuid = "other"
        others.removeLast()
        let services = PreviewCardDetail.services(alerts: PreviewPrices.alerts(cardId: PreviewCardDetail.cardId, language: "en") + others)
        let model = started(services, isPro: true)
        await waitUntil("alerts") { model.alerts != nil }
        XCTAssertEqual(model.alerts?.map(\.uuid), ["alert-1", "alert-2"])
    }

    func testCreatingTheFirstAlertAsksForNotificationsAndLaterOnesDoNot() async throws {
        let model = started(PreviewCardDetail.services(alerts: []), isPro: true)
        await waitUntil("prices") { model.alerts != nil && !model.alertQuotes.isEmpty }
        let quote = try XCTUnwrap(model.alertQuotes.first)
        let first = await model.createAlert(quote, direction: .above, thresholdMinor: 150)
        XCTAssertTrue(first)
        await waitUntil("listed") { model.alerts?.count == 1 }
        let alert = model.alerts![0]
        XCTAssertEqual(alert.source, .tcgplayer)
        XCTAssertEqual(alert.variant, .holo)
        XCTAssertEqual(alert.currency, "USD")
        XCTAssertEqual(alert.cardLanguage, "en")
        XCTAssertTrue(alert.armed)
        XCTAssertEqual(alert.createdAt, PreviewPrices.today.startOfDayUTC.plus(hours: 12))

        let second = await model.createAlert(quote, direction: .below, thresholdMinor: 50)
        XCTAssertFalse(second)
        // A threshold that isn't positive is never stored.
        let zero = await model.createAlert(quote, direction: .below, thresholdMinor: 0)
        XCTAssertFalse(zero)
        await waitUntil("two") { model.alerts?.count == 2 }

        model.deleteAlert(alert.uuid)
        await waitUntil("deleted") { model.alerts?.count == 1 }
    }

    func testAFurtherAlertAsksWhileTheSystemHasNotAskedYet() async throws {
        // Restored alerts are there already, armed; the system never showed the permission question.
        let services = PreviewCardDetail.services(
            alerts: PreviewPrices.alerts(cardId: PreviewCardDetail.cardId, language: "en"), notificationsUndetermined: true
        )
        let model = started(services, isPro: true)
        await waitUntil("prices") { model.alerts != nil && !model.alertQuotes.isEmpty }
        let quote = try XCTUnwrap(model.alertQuotes.first)
        let asks = await model.createAlert(quote, direction: .above, thresholdMinor: 150)
        XCTAssertTrue(asks)
    }

    // MARK: What the screen opens

    func testTheCopySheetGetsTheCopyItsCollectionsAndItsWrites() async throws {
        let services = PreviewCardDetail.services()
        let model = started(services)
        await waitUntil("loaded") { model.state.detail != nil && !model.state.collectionCopyIds.isEmpty }
        let copy = try XCTUnwrap(model.state.detail?.copies.first { $0.copy.id == 2 }?.copy)
        let request = try XCTUnwrap(model.copySheetRequest(for: copy) { _ in })
        XCTAssertEqual(request.title, "003 Venusaur ex, 151")
        XCTAssertEqual(request.initialCollectionIds, [7])
        XCTAssertEqual(request.prints.count, 2)
        XCTAssertNotNil(request.onDelete)
        XCTAssertNotNil(request.photo)

        var edited = copy
        edited.quantity = 3
        // The sheet awaits the write: once it returns, the copy is stored.
        try await request.onSave(edited, [8])
        await waitUntil("saved") { model.state.detail?.copies.first { $0.copy.id == 2 }?.copy.quantity == 3 }
        await waitUntil("moved") { model.collectionIds(of: 2) == [8] }

        let new = try XCTUnwrap(model.copySheetRequest(for: CardDetailRules.newCopy(of: model.state.detail!.card)) { _ in })
        XCTAssertNil(new.onDelete)
        XCTAssertNil(new.photo)
        XCTAssertEqual(new.initialCollectionIds, [])
        try await new.onSave(new.copy, [])
        await waitUntil("added") { model.state.detail?.copies.count == 4 }

        try await request.onDelete?()
        await waitUntil("deleted") { model.state.detail?.copies.count == 3 }
    }

    func testAFailedCopyWriteReachesTheSheet() async throws {
        // No store: the write can't happen, and the sheet must hear so instead of closing as if it had.
        let model = CardDetailViewModel(services: CardDetailServices(), cardId: PreviewCardDetail.cardId, language: "en")
        let copy = OwnedCopyEntity(cardId: PreviewCardDetail.cardId, cardLanguage: "en", createdAt: .epoch)
        do {
            try await model.save(copy, collectionIds: [])
            XCTFail("expected the save to throw")
        } catch is CopyStoreMissing {}
        do {
            try await model.delete(copyId: 2)
            XCTFail("expected the delete to throw")
        } catch is CopyStoreMissing {}
    }

    func testTheViewerOpensOnTheRequestedPageWithinRange() async {
        let model = started(PreviewCardDetail.services())
        await waitUntil("loaded") { model.state.detail != nil }
        // The sample has no art and no photos: nothing to view.
        XCTAssertNil(model.viewerRequest(page: 0))
    }
}
