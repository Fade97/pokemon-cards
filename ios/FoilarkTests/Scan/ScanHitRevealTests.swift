// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of `HitRevealTest.kt` (the threshold rule itself is tested in FoilarkCore).
final class ScanHitRevealTests: XCTestCase {
    private func price(_ source: PriceSource, _ minor: Int64, _ variant: PriceVariant = .normal, currency: String? = nil) -> CachedPriceEntity {
        ScanTestData.price(source, variant, minor, currency: currency)
    }

    private func hit(_ prices: CachedPriceEntity..., lang: String = "en", wishlist: Bool = false, copyId: Int64 = 1) -> LastScan.Added {
        LastScan.Added(card: ScanTestData.ref("006", lang: lang), copyId: copyId, prices: prices, wishlistFound: wishlist,
                       decision: copyId)
    }

    func testThresholdIsTwentyInEachMarketsOwnCurrency() {
        XCTAssertEqual(HitReveal.Threshold(amountMinor: 2000, currency: "EUR"), HitReveal.threshold(.cardmarket))
        XCTAssertEqual(HitReveal.Threshold(amountMinor: 2000, currency: "USD"), HitReveal.threshold(.tcgplayer))
        XCTAssertEqual("€20", Money.formatWhole(2000, currency: "EUR", locale: Locale(identifier: "en_US")))
        XCTAssertEqual("$20", Money.formatWhole(2000, currency: "USD", locale: Locale(identifier: "en_US")))
    }

    func testValuableFromTheThresholdUpInTheMainMarket() {
        XCTAssertFalse(hit(price(.cardmarket, 1999)).isValuable(.cardmarket))
        XCTAssertTrue(hit(price(.cardmarket, 2000)).isValuable(.cardmarket))
        XCTAssertTrue(hit(price(.tcgplayer, 4500)).isValuable(.tcgplayer))
    }

    func testValuableNeverUsesTheOtherMarketsPrice() {
        // €60 on Cardmarket, nothing on TCGplayer: for a TCGplayer user it is not valuable, not "€60 ≥ $20".
        let euroOnly = hit(price(.cardmarket, 6000))
        XCTAssertFalse(euroOnly.isValuable(.tcgplayer))
        XCTAssertTrue(euroOnly.isValuable(.cardmarket))
        XCTAssertFalse(hit(price(.tcgplayer, 6000)).isValuable(.cardmarket))
        // TCGplayer doesn't price a German print, so its English price never makes the German copy valuable.
        XCTAssertFalse(hit(price(.tcgplayer, 6000), lang: "de").isValuable(.tcgplayer))
        // A price stored in an unexpected currency is not compared with the threshold either.
        XCTAssertFalse(hit(price(.tcgplayer, 6000, currency: "EUR")).isValuable(.tcgplayer))
    }

    func testValuableFollowsTheCopysFinishAndNeedsAPrice() {
        var normal = hit(price(.cardmarket, 800), price(.cardmarket, 2500, .reverseHolo))
        XCTAssertFalse(normal.isValuable(.cardmarket))
        normal.variant = CopyVariant().withFinish(.reverseHolo)
        XCTAssertTrue(normal.isValuable(.cardmarket))
        XCTAssertFalse(hit().isValuable(.cardmarket))
    }

    func testFeelEachKindOfHitHasItsOwnWishlistBeforeValue() {
        let cm = PriceSource.cardmarket
        XCTAssertEqual(.queued, HitFeel.of(.queued(LastScan.Queued(card: ScanTestData.ref("006"), reason: .numberNotRead, itemId: 1)), primary: cm))
        XCTAssertEqual(.added, HitFeel.of(.added(hit(price(cm, 500))), primary: cm))
        XCTAssertEqual(.valuable, HitFeel.of(.added(hit(price(cm, 5000))), primary: cm))
        XCTAssertEqual(.wishlist, HitFeel.of(.added(hit(price(cm, 5000), wishlist: true)), primary: cm))
    }

    func testHapticOnANewDecisionOnlyNotOnUndoOrReturning() throws {
        let cm = PriceSource.cardmarket
        let empty = ScanTray()
        let one = empty.record(.added(hit(price(cm, 5000), copyId: 1)))
        XCTAssertEqual(.valuable, HitFeel.between(empty, one, primary: cm, hitOnScreen: false))
        let two = one.record(.added(hit(price(cm, 100), copyId: 2)))
        XCTAssertEqual(.added, HitFeel.between(one, two, primary: cm, hitOnScreen: true))
        // Undo brings the valuable one back as the latest: no buzz.
        XCTAssertNil(HitFeel.between(two, try XCTUnwrap(two.undo()).tray, primary: cm, hitOnScreen: true))
        // Coming back to the screen: the same tray on both sides.
        XCTAssertNil(HitFeel.between(one, one, primary: cm, hitOnScreen: true))
    }

    func testHapticALatePriceThatMakesTheHitValuableBuzzesOnceWhileTheCardIsInView() {
        let cm = PriceSource.cardmarket
        let added = ScanTray().record(.added(hit(copyId: 7)))
        let priced = added.withPrices(7, [price(cm, 3000)])
        XCTAssertEqual(.valuable, HitFeel.between(added, priced, primary: cm, hitOnScreen: true))
        // The camera already moved on to the next card: no late buzz that would seem to be about that one.
        XCTAssertNil(HitFeel.between(added, priced, primary: cm, hitOnScreen: false))
        // A late price under the threshold, or in the other market only, stays quiet.
        XCTAssertNil(HitFeel.between(added, added.withPrices(7, [price(cm, 300)]), primary: cm, hitOnScreen: true))
        XCTAssertNil(HitFeel.between(added, added.withPrices(7, [price(.tcgplayer, 9000)]), primary: cm, hitOnScreen: true))
        // Prices that were already there changing (a different finish chosen) is not an arrival.
        XCTAssertNil(HitFeel.between(priced, priced.withPrices(7, [price(cm, 4000)]), primary: cm, hitOnScreen: true))
        // A wanted card already had its own haptic when it was added.
        let wanted = ScanTray().record(.added(hit(copyId: 8, wishlist: true)))
        XCTAssertNil(HitFeel.between(wanted, wanted.withPrices(8, [price(cm, 3000)]), primary: cm, hitOnScreen: true))
    }

    func testHaloOnlyForAValuableHitTheCameraStillMeansAndNeverWithAnimationsOff() {
        let cm = PriceSource.cardmarket
        let valuable = hit(price(cm, 5000))
        XCTAssertTrue(HitFeel.showsValueHalo(valuable, hint: .done, primary: cm, reducedMotion: false))
        XCTAssertFalse(HitFeel.showsValueHalo(valuable, hint: .done, primary: cm, reducedMotion: true))
        XCTAssertFalse(HitFeel.showsValueHalo(valuable, hint: .reading, primary: cm, reducedMotion: false))
        XCTAssertFalse(HitFeel.showsValueHalo(nil, hint: .done, primary: cm, reducedMotion: false))
        XCTAssertFalse(HitFeel.showsValueHalo(hit(price(cm, 500)), hint: .done, primary: cm, reducedMotion: false))
        XCTAssertFalse(HitFeel.showsValueHalo(valuable, hint: .done, primary: .tcgplayer, reducedMotion: false))
    }
}
