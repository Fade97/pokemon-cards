// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of android `FeaturedSetTest`: the set on the Collections foil cover (#156).
final class HomeFeaturedSetTests: XCTestCase {
    private func row(_ id: String, _ valueMinor: Int64?) -> SetRowUi {
        SetRowUi(
            completion: SetCompletion(setId: id, name: "Set \(id)", region: .international, printedTotal: 100, ownedNumbers: 1, copies: 1),
            ownedSlots: [],
            value: valueMinor.map { CollectionValue(amountMinor: $0, source: .cardmarket, unpricedCopies: 0) }
        )
    }

    private var sets: [SetRowUi] { [row("a", 1_200), row("b", 68_420), row("c", nil), row("d", 9_900)] }

    private func featuredId(_ sets: [SetRowUi], _ pinned: String?) -> String? {
        CollectionsHome.featuredSet(sets, pinnedId: pinned)?.completion.setId
    }

    func testWithoutPinTheMostValuableSetIsFeatured() {
        XCTAssertEqual(featuredId(sets, nil), "b")
    }

    func testAPinnedSetWinsOverTheMostValuable() {
        XCTAssertEqual(featuredId(sets, "c"), "c")
    }

    func testAPinnedSetOutsideTheListFallsBackToTheMostValuable() {
        // Pinned set hidden by the language filter, or no copies left.
        XCTAssertEqual(featuredId(sets, "gone"), "b")
    }

    func testWithoutPricesOrOnATieTheEarlierSetWins() {
        XCTAssertEqual(featuredId([row("a", nil), row("b", 0), row("c", nil)], nil), "a")
        XCTAssertEqual(featuredId([row("a", 10), row("b", 500), row("c", 500)], nil), "b")
    }

    func testNoSetsMeansNoCover() {
        XCTAssertNil(CollectionsHome.featuredSet([], pinnedId: "a"))
    }

    func testOtherSetsKeepTheirOrderWithoutTheFeaturedOne() {
        let state = CollectionsUiState(sets: sets, featured: CollectionsHome.featuredSet(sets, pinnedId: nil))
        XCTAssertEqual(state.otherSets.map(\.completion.setId), ["a", "c", "d"])
    }
}

/// Port of android `BinderCoversTest`: the binder cover (#172), the user's pick while it is in the binder, else the
/// most valuable card.
final class HomeBinderCoverTests: XCTestCase {
    private let set = CardSetEntity(id: "sv03.5", name: "151", series: "SV", language: "en", printedTotal: 165, region: .international)

    /// Copy `id` of card `number`; copies of one number share the card, and so its art.
    private func copy(_ id: Int64, number: Int? = nil, art: Bool = true, language: String = "en") -> CopyWithCard {
        let n = String(format: "%03d", number ?? Int(id))
        return CopyWithCard(
            copy: OwnedCopyEntity(id: id, uuid: "u-\(id)", cardId: "sv03.5-\(n)", cardLanguage: language, createdAt: Instant(epochMilliseconds: 0)),
            card: CardEntity(
                id: "sv03.5-\(n)", setId: "sv03.5", localId: n, name: "Card \(n)", language: language,
                imageUrl: art ? "https://assets.tcgdex.net/en/sv/sv03.5/\(n)" : nil
            ),
            set: set
        )
    }

    private func eur(_ amount: Int64) -> PriceQuote {
        PriceQuote(source: .cardmarket, variant: .normal, amountMinor: amount, currency: "EUR", priceDate: nil, fetchedAt: Instant(epochMilliseconds: 0))
    }

    private func usd(_ amount: Int64) -> PriceQuote {
        PriceQuote(source: .tcgplayer, variant: .normal, amountMinor: amount, currency: "USD", priceDate: nil, fetchedAt: Instant(epochMilliseconds: 0))
    }

    private func cover(_ copies: [CopyWithCard], _ picked: String?, _ quotes: [Int64: PriceQuote]) -> CollectionsHome.BinderCover? {
        CollectionsHome.binderCover(copies, pickedUuid: picked, quotes: quotes, currency: "EUR")
    }

    func testEmptyBinderHasNoCover() {
        XCTAssertNil(cover([], nil, [:]))
        XCTAssertNil(cover([], "u-1", [:]))
    }

    func testAutomaticCoverIsTheMostValuableCard() throws {
        let result = try XCTUnwrap(cover([copy(1), copy(2), copy(3)], nil, [1: eur(100), 2: eur(4_500), 3: eur(900)]))
        XCTAssertEqual(result.copy.copy.id, 2)
        XCTAssertFalse(result.picked)
    }

    func testAutomaticCoverNeverComparesAcrossCurrencies() throws {
        // 50 000 USD cents is not "more" than 900 EUR cents: the binder's own currency ranks first, as in its Value sort.
        let result = try XCTUnwrap(cover([copy(1), copy(2)], nil, [1: usd(50_000), 2: eur(900)]))
        XCTAssertEqual(result.copy.copy.id, 2)
    }

    func testAPricedCardWinsOverAnUnpricedOneWithArt() {
        XCTAssertEqual(cover([copy(1), copy(2, art: false)], nil, [2: eur(10)])?.copy.copy.id, 2)
    }

    func testWithoutPricesTheFirstCardWithArtInListOrderIsTheCover() {
        XCTAssertEqual(cover([copy(1, art: false), copy(2), copy(3)], nil, [:])?.copy.copy.id, 2)
    }

    func testWithoutPricesOrArtTheFirstCardIsTheCover() {
        XCTAssertEqual(cover([copy(1, art: false), copy(2, art: false)], nil, [:])?.copy.copy.id, 1)
    }

    func testThePickedCardWinsOverTheMostValuable() throws {
        let result = try XCTUnwrap(cover([copy(1), copy(2)], "u-1", [2: eur(4_500)]))
        XCTAssertEqual(result.copy.copy.id, 1)
        XCTAssertTrue(result.picked)
    }

    func testAPickNoLongerInTheBinderFallsBackToTheAutomaticCover() throws {
        let result = try XCTUnwrap(cover([copy(1), copy(2)], "u-9", [2: eur(4_500)]))
        XCTAssertEqual(result.copy.copy.id, 2)
        XCTAssertFalse(result.picked)
    }

    func testChoicesAreOnePerPrintMostValuableFirst() {
        // Copies 1 and 3 are the same card (number 1); 4 is the same number in German, another print.
        let copies = [copy(1, number: 1), copy(2, number: 2), copy(3, number: 1), copy(4, number: 1, language: "de")]
        let choices = CollectionsHome.coverChoices(copies, pickedUuid: nil, quotes: [2: eur(500), 1: eur(100), 3: eur(100)], currency: "EUR")
        XCTAssertEqual(choices.map(\.copy.id), [2, 1, 4])
    }

    func testChoicesKeepThePickedCopyOfItsPrint() {
        let copies = [copy(1, number: 1), copy(2, number: 2), copy(3, number: 1)]
        let choices = CollectionsHome.coverChoices(copies, pickedUuid: "u-3", quotes: [:], currency: "EUR")
        XCTAssertEqual(choices.map(\.copy.id), [3, 2])
    }
}

/// Port of android `PercentChangeTest` (#173).
final class HomePercentChangeTests: XCTestCase {
    func testAChangeThatRoundsToZeroPercentHasNoPercentage() {
        // 684,00 € to 684,20 €: +0.03 %, which would read "+0 %" next to an up arrow.
        XCTAssertNil(CollectionsHome.percentChange(from: 68_400, to: 68_420))
        XCTAssertNil(CollectionsHome.percentChange(from: 100, to: 100))
        XCTAssertNil(CollectionsHome.percentChange(from: 0, to: 50))
        XCTAssertNotNil(CollectionsHome.percentChange(from: 1_000, to: 1_001))
        XCTAssertNotNil(CollectionsHome.percentChange(from: 100, to: 112))
    }

    func testSmallChangesKeepOneDecimal() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(CollectionsHome.percentChange(from: 1_000, to: 1_001, locale: locale), "0.1%")
        XCTAssertEqual(CollectionsHome.percentChange(from: 100, to: 112, locale: locale), "12%")
        XCTAssertEqual(CollectionsHome.percentChange(from: 200, to: 150, locale: locale), "25%")
    }
}

/// Port of android `CollectionsViewTest`: the Sets / Binders / Wishlist switch (#164) remembers the last view.
@MainActor
final class CollectionsViewKindTests: XCTestCase {
    func testSwitchOrderIsSetsBindersWishlist() {
        XCTAssertEqual(CollectionsViewKind.allCases, [.sets, .binders, .wishlist])
    }

    func testAStoredNameRestoresItsView() {
        for kind in CollectionsViewKind.allCases {
            XCTAssertEqual(CollectionsViewKind.fromStored(kind.rawValue), kind)
        }
    }

    func testNothingOrAnUnknownNameMeansSets() {
        XCTAssertEqual(CollectionsViewKind.fromStored(nil), .sets)
        XCTAssertEqual(CollectionsViewKind.fromStored(""), .sets)
        // A view a later version dropped, or a different case.
        XCTAssertEqual(CollectionsViewKind.fromStored("TRADES"), .sets)
        XCTAssertEqual(CollectionsViewKind.fromStored("binders"), .sets)
    }

    func testTheChosenViewSurvivesANewSettingsInstance() throws {
        let suite = "foilark.tests.collections-view.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults)
        XCTAssertNil(settings.collectionsView)

        settings.collectionsView = CollectionsViewKind.wishlist.rawValue
        // A new instance reads the same defaults, as after an app restart.
        XCTAssertEqual(CollectionsViewKind.fromStored(AppSettingsStore(defaults: defaults).collectionsView), .wishlist)

        settings.collectionsView = nil
        XCTAssertNil(AppSettingsStore(defaults: defaults).collectionsView)
    }
}
