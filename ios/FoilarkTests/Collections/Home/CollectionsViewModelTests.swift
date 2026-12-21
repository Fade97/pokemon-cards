// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The Collections home view model over the sample collection (`PreviewCollectionsHomeSource`), derived from the rules
/// of android `CollectionsViewModel`: the value header, the set rows and their order, the featured set, the binder
/// covers, the language filter, the weekly trend, the recaps and the remembered view.
@MainActor
final class CollectionsViewModelTests: XCTestCase {
    private let december13 = LocalDate(year: 2026, month: 12, day: 13)!

    private func loaded(
        _ source: PreviewCollectionsHomeSource = PreviewCollectionsHomeSource(),
        priceSource: PriceSource = .tcgplayer,
        isPro: Bool = false,
        pinned: String? = nil,
        storedView: String? = nil,
        saveView: @escaping (String) -> Void = { _ in },
        opened: Set<String> = [],
        markOpened: @escaping (String) -> Void = { _ in }
    ) async throws -> (CollectionsViewModel, Task<Void, Never>) {
        let today = december13
        let model = CollectionsViewModel(
            source: source, priceSource: priceSource, isPro: isPro, pinnedSet: pinned, storedView: storedView,
            saveView: saveView, openedRecaps: opened, markRecapOpened: markOpened, today: { today },
            zone: TimeZone(identifier: "UTC")!
        )
        let task = Task { await model.run() }
        try await waitUntil { !model.state.loading && model.wishlist != nil }
        return (model, task)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            if ContinuousClock.now > deadline {
                XCTFail("the model did not settle")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testTheValueHeaderSumsEveryCopyInTheMainMarket() async throws {
        let (model, task) = try await loaded()
        defer { task.cancel() }
        let state = model.state
        XCTAssertEqual(state.totalCopies, 12)
        let value = try XCTUnwrap(state.value)
        // TCGplayer prices English cards only: the four German copies and the Japanese one have no USD price.
        XCTAssertEqual(value.pricedCopies, 7)
        XCTAssertEqual(value.unpricedCopies, 5)
        XCTAssertEqual(value.amountMinor, 67 + 650 + 420 + 425 + 310 + 50 + 28)
        XCTAssertEqual(value.currency, "USD")
        XCTAssertEqual(state.priceDate, LocalDate(year: 2026, month: 11, day: 17)!.startOfDayUTC)
        XCTAssertEqual(state.languages, ["de", "en", "ja"])
    }

    func testSetsComeInternationalFirstThenByNameAndTheMostValuableIsFeatured() async throws {
        let (model, task) = try await loaded()
        defer { task.cancel() }
        let state = model.state
        XCTAssertEqual(state.sets.map(\.completion.setId), ["sv03.5", "sv08", "SV2a"])
        XCTAssertEqual(state.featured?.completion.setId, "sv03.5")
        XCTAssertFalse(state.featuredPinned)
        XCTAssertEqual(state.otherSets.map(\.completion.setId), ["sv08", "SV2a"])
        let featured = try XCTUnwrap(state.featured)
        // 001, 003, 004, 006, 009, 025, 151: German and English prints of one number count once.
        XCTAssertEqual(featured.progress, SetProgress(base: 7, printedTotal: 165, secret: 0))
        XCTAssertEqual(featured.completion.copies, 10)
        XCTAssertEqual(featured.series, "Scarlet & Violet")
        // Newest first, cards with art only, three at most.
        XCTAssertEqual(featured.art.map(\.localId), ["025", "151", "009"])
    }

    func testAPinnedSetTakesTheCover() async throws {
        let (model, task) = try await loaded(pinned: "sv08")
        defer { task.cancel() }
        XCTAssertEqual(model.state.featured?.completion.setId, "sv08")
        XCTAssertTrue(model.state.featuredPinned)
        model.setPinnedSet(nil)
        XCTAssertEqual(model.state.featured?.completion.setId, "sv03.5")
    }

    func testTheLanguageFilterNarrowsSetsAndValues() async throws {
        let (model, task) = try await loaded()
        defer { task.cancel() }
        model.toggleLanguage("de")
        XCTAssertEqual(model.state.selectedLanguages, ["de"])
        XCTAssertEqual(model.state.sets.map(\.completion.setId), ["sv03.5"])
        XCTAssertEqual(model.state.sets.first?.progress.base, 4)
        // German cards have no TCGplayer price: the set says so instead of a value.
        XCTAssertEqual(model.state.sets.first?.value?.pricedCopies, 0)
        // The header still counts every copy (it says "all languages").
        XCTAssertEqual(model.state.totalCopies, 12)
        model.toggleLanguage("en")
        XCTAssertEqual(model.state.selectedLanguages, ["de", "en"])
        XCTAssertEqual(model.state.sets.map(\.completion.setId), ["sv03.5", "sv08"])
        model.toggleLanguage(nil)
        XCTAssertEqual(model.state.selectedLanguages, [])
        XCTAssertEqual(model.state.sets.count, 3)
    }

    func testBinderCoversAreThePickOrTheMostValuableCard() async throws {
        let (model, task) = try await loaded()
        defer { task.cancel() }
        // Trade binder: Pikachu (USD 0.67) and the German Glurak-ex, priced by Cardmarket only (EUR 7.87): the binder's
        // currency ranks first.
        XCTAssertEqual(model.state.covers[1]?.copy.copy.id, 12)
        XCTAssertEqual(model.state.covers[2]?.copy.copy.id, 5)
        // All cards: Mew ex, the most valuable USD card.
        XCTAssertEqual(model.state.allCardsCover?.copy.copy.id, 11)
    }

    func testFreeUsersGetTheWeeklyDirectionOnly() async throws {
        let (model, task) = try await loaded()
        defer { task.cancel() }
        let sparks = try XCTUnwrap(model.weeklyChanges["sv08"])
        XCTAssertTrue(sparks is WeeklyDirection)
        XCTAssertEqual(sparks.direction, .up)
        XCTAssertNil(model.weeklyChanges["SV2a"], "no week-ago price, no trend")
    }

    func testTheViewIsRestoredAndRemembered() async throws {
        var saved: [String] = []
        let (model, task) = try await loaded(storedView: "BINDERS", saveView: { saved.append($0) })
        defer { task.cancel() }
        XCTAssertEqual(model.view, .binders)
        model.showView(.wishlist)
        XCTAssertEqual(model.view, .wishlist)
        XCTAssertEqual(saved, ["WISHLIST"])
    }

    func testLastMonthsRecapWaitsUntilOpened() async throws {
        var marked: [String] = []
        let (model, task) = try await loaded(markOpened: { marked.append($0) })
        defer { task.cancel() }
        XCTAssertEqual(model.recaps, [RecapEntry(period: .month(YearMonth(year: 2026, month: 11)!), new: true)])
        model.showRecap(.month(YearMonth(year: 2026, month: 11)!))
        XCTAssertEqual(marked, ["2026-11"])
        XCTAssertEqual(model.recaps.first?.new, false)
        let recap = try XCTUnwrap(model.recap)
        XCTAssertEqual(recap.cardsAdded, 12)
        XCTAssertEqual(recap.topFind?.card.name, "Mew ex")
        XCTAssertNil(recap.valueChange, "free: no history, no value change")
        model.closeRecap()
        XCTAssertNil(model.recap)
    }

    func testAnOpenedRecapIsNotNew() async throws {
        let (model, task) = try await loaded(opened: ["2026-11"])
        defer { task.cancel() }
        XCTAssertEqual(model.recaps.map(\.new), [false])
    }

    func testTheWishlistCountsOnlyCardsNotOwnedYet() async throws {
        var source = PreviewCollectionsHomeSource()
        source.wishlist[0].owned = 1
        let (model, task) = try await loaded(source)
        defer { task.cancel() }
        XCTAssertEqual(model.wishlist?.count, 2)
        XCTAssertEqual(model.wishlistCount, 1)
    }

    func testAnEmptyCollectionIsLoadedWithNoCopies() async throws {
        let (model, task) = try await loaded(.empty)
        defer { task.cancel() }
        XCTAssertEqual(model.state.totalCopies, 0)
        XCTAssertTrue(model.state.sets.isEmpty)
        XCTAssertNil(model.state.featured)
        XCTAssertTrue(model.recaps.isEmpty)
        XCTAssertEqual(model.wishlistCount, 0)
    }

    func testCardmarketValuesEveryLanguage() async throws {
        let (model, task) = try await loaded(priceSource: .cardmarket)
        defer { task.cancel() }
        let value = try XCTUnwrap(model.state.value)
        XCTAssertEqual(value.currency, "EUR")
        // Every copy but the Japanese one has a Cardmarket price.
        XCTAssertEqual(value.unpricedCopies, 1)
    }
}

/// The built texts of the home, including the plurals with several arguments, which the catalog spells as
/// substitutions.
final class CollectionsHomeLabelTests: XCTestCase {
    func testPluralsWithSeveralArguments() {
        XCTAssertEqual(CollectionsHome.plural("collections_set_row", 165, "151", 87, 165), "151, 87 of 165 cards")
        XCTAssertEqual(CollectionsHome.plural("collections_set_row", 1, "Promo", 1, 1), "Promo, 1 of 1 card")
        XCTAssertEqual(CollectionsHome.plural("collections_set_value_coverage", 10, 5, 10), "5 of 10 copies priced")
        XCTAssertEqual(CollectionsHome.plural("collections_value_coverage", 12, 6, 12, "USD"), "6 of 12 copies priced in USD")
        XCTAssertEqual(CollectionsHome.plural("weekly_change_covered", 1, 0, 1), "0 of 1 priced copy")
        XCTAssertEqual(
            CollectionsHome.plural("weekly_change_covered_description", 10, 8, 10), "for 8 of 10 priced copies"
        )
    }

    func testPluralsWithOneArgument() {
        XCTAssertEqual(CollectionsHome.plural("collections_cards_count", 1), "1 copy")
        XCTAssertEqual(CollectionsHome.plural("collections_cards_count", 30), "30 copies")
        XCTAssertEqual(CollectionsHome.plural("collections_summary", 12), "All cards, 12 copies")
        XCTAssertEqual(CollectionsHome.plural("collections_sets_count", 3), "3 sets")
    }

    func testFreeWeeklyTextsSayOnlyTheDirection() {
        let up = WeeklyDirection(direction: .up, coveredCopies: 2, pricedCopies: 2)
        XCTAssertEqual(CollectionsHome.weeklyChangeParts(up), ["7-day price trend is up"])
        let partial = WeeklyDirection(direction: .down, coveredCopies: 8, pricedCopies: 10)
        XCTAssertEqual(CollectionsHome.weeklyChangeParts(partial), ["7-day price trend is down", "8 of 10 priced copies"])
        XCTAssertEqual(
            CollectionsHome.weeklyChangeDescription(partial), "7-day price trend is down, for 8 of 10 priced copies"
        )
    }

    func testSetCoverageSaysWhatTheValueCovers() {
        let completion = SetCompletion(setId: "a", name: "151", region: .international, printedTotal: 165, ownedNumbers: 7, copies: 10)
        let unpriced = SetRowUi(
            completion: completion, ownedSlots: [],
            value: CollectionValue(amountMinor: 0, source: .tcgplayer, unpricedCopies: 10), source: .tcgplayer
        )
        XCTAssertEqual(CollectionsHome.valueCoverage(unpriced), "No TCGplayer price")
        let partial = SetRowUi(
            completion: completion, ownedSlots: [],
            value: CollectionValue(amountMinor: 1_725, source: .tcgplayer, unpricedCopies: 4, pricedCopies: 6), source: .tcgplayer
        )
        XCTAssertTrue(CollectionsHome.partial(partial))
        XCTAssertEqual(CollectionsHome.valueCoverage(partial), "6 of 10 copies priced")
    }
}
