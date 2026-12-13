// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Shared helpers of the Scan tests (Android `ref` / `price` in the `ui/scan` tests).
enum ScanTestData {
    static func ref(_ localId: String, lang: String = "en") -> RefCard {
        RefCard(key: "\(lang)/sv03.5-\(localId)", cardId: "sv03.5-\(localId)", lang: lang, setId: "sv03.5", setName: "151",
                localId: localId, official: 165, name: "Card \(localId)", imageUrl: "")
    }

    static func price(_ source: PriceSource, _ variant: PriceVariant = .normal, _ minor: Int64, currency: String? = nil,
                      cardId: String = "c") -> CachedPriceEntity {
        CachedPriceEntity(cardId: cardId, source: source, variant: variant, currency: currency ?? source.currency, trend: minor,
                          low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch)
    }
}

/// Port of `ScanTrayTest.kt`.
final class ScanTrayTests: XCTestCase {
    private func ref(_ localId: String, lang: String = "en") -> RefCard { ScanTestData.ref(localId, lang: lang) }

    private let prices = [
        ScanTestData.price(.cardmarket, .normal, 840),
        ScanTestData.price(.cardmarket, .reverseHolo, 1500),
        ScanTestData.price(.tcgplayer, .normal, 900),
    ]

    private func added(_ card: RefCard, copyId: Int64, prices: [CachedPriceEntity] = [], wishlist: Bool = false,
                       decision: Int64 = 0) -> LastScan {
        .added(LastScan.Added(card: card, copyId: copyId, prices: prices, wishlistFound: wishlist, decision: decision))
    }

    func testSessionValueSumsAddedCardsInOneMarketCountsUnpricedOnesAndUndoTakesThemOut() throws {
        var tray = ScanTray()
            .record(added(ref("001"), copyId: 1, prices: prices))
            .record(added(ref("002"), copyId: 2))
            .record(.queued(LastScan.Queued(card: ref("003"), reason: .numberNotRead, itemId: 9)))
            .record(added(ref("004", lang: "de"), copyId: 3, prices: prices))

        XCTAssertEqual(CollectionValue(amountMinor: 1680, source: .cardmarket, unpricedCopies: 1, pricedCopies: 2), tray.value(.cardmarket))
        // TCGplayer doesn't price the German copy: it counts as unpriced in USD, never as its EUR price.
        XCTAssertEqual(CollectionValue(amountMinor: 900, source: .tcgplayer, unpricedCopies: 2, pricedCopies: 1), tray.value(.tcgplayer))
        // The hit itself still shows a price: Cardmarket's, as the card screen does.
        XCTAssertEqual(.cardmarket, try XCTUnwrap(tray.latest?.asAdded?.ownQuote(.tcgplayer)).source)

        tray = try XCTUnwrap(tray.undo()).tray
        XCTAssertEqual(840, tray.value(.cardmarket).amountMinor)
    }

    func testSessionValueFollowsTheChosenFinishAndPricesArrivingLater() {
        let tray = ScanTray().record(added(ref("001"), copyId: 1)).withPrices(1, prices)
        XCTAssertEqual(840, tray.value(.cardmarket).amountMinor)

        let reverse = tray.withVariant(1, CopyVariant().withFinish(.reverseHolo))
        XCTAssertEqual(1500, reverse.value(.cardmarket).amountMinor)
        // TCGplayer has no reverse holo price here: the card is unpriced there, not valued as the normal print.
        XCTAssertEqual(0, reverse.value(.tcgplayer).pricedCopies)
    }

    func testSessionValueKeepsCardsPastTheUndoLimit() {
        var tray = ScanTray()
        for i in 0..<(ScanTray.maxUndo + 3) { tray = tray.record(added(ref("001"), copyId: Int64(i), prices: prices)) }

        XCTAssertEqual(ScanTray.maxUndo, tray.history.count)
        let value = tray.value(.cardmarket)
        XCTAssertEqual(Int64(ScanTray.maxUndo + 3) * 840, value.amountMinor)
        XCTAssertEqual(ScanTray.maxUndo + 3, value.pricedCopies)
        XCTAssertEqual(Int64(ScanTray.maxUndo + 3) * 900, tray.value(.tcgplayer).amountMinor)
    }

    func testUndoGoesBackOneDecisionAtATimeWithTheChosenFinishAndThenStops() throws {
        let holo = CopyVariant().withFinish(.holo)
        var tray = ScanTray()
            .record(added(ref("001"), copyId: 11))
            .withVariant(11, holo)
            .record(.queued(LastScan.Queued(card: ref("002"), reason: .numberNotRead, itemId: 5)))
            .record(added(ref("003"), copyId: 12))
        XCTAssertEqual(3, tray.scanned)
        XCTAssertEqual(2, tray.added)
        XCTAssertEqual(1, tray.queued)
        XCTAssertEqual(3, tray.decisions)

        let third = try XCTUnwrap(tray.undo())
        XCTAssertEqual(12, third.scan.asAdded?.copyId)
        tray = third.tray
        XCTAssertEqual(2, tray.scanned)
        XCTAssertEqual(ref("003"), tray.removed)
        // Undo is not a new decision: no haptic.
        XCTAssertEqual(3, tray.decisions)

        let second = try XCTUnwrap(tray.undo())
        XCTAssertEqual(5, second.scan.asQueued?.itemId)
        tray = second.tray
        // Undoing the queued card takes it off the "need checking" count, not the added one.
        XCTAssertEqual(1, tray.added)
        XCTAssertEqual(0, tray.queued)
        // The card before comes back with the finish the user chose for it.
        let latest = try XCTUnwrap(tray.latest?.asAdded)
        XCTAssertEqual(11, latest.copyId)
        XCTAssertEqual(holo, latest.variant)

        tray = try XCTUnwrap(tray.undo()).tray
        XCTAssertEqual(0, tray.scanned)
        XCTAssertFalse(tray.canUndo)
        // Exhausted: a further press has nothing to take back, so it can't reach older copies.
        XCTAssertNil(tray.undo())
    }

    func testANewDecisionClearsTheTakenBackNote() throws {
        let tray = try XCTUnwrap(ScanTray().record(added(ref("001"), copyId: 1)).undo()).tray
        XCTAssertEqual(ref("001"), tray.removed)
        let next = tray.record(added(ref("002"), copyId: 2))
        XCTAssertNil(next.removed)
        XCTAssertTrue(next.canUndo)
    }

    func testVariantChangesTouchOnlyTheirCopy() throws {
        let tray = ScanTray()
            .record(added(ref("001"), copyId: 1))
            .record(added(ref("001"), copyId: 2))
            .withVariant(2, CopyVariant().withFinish(.reverseHolo))
        let first = try XCTUnwrap(tray.history[0].asAdded)
        let second = try XCTUnwrap(tray.history[1].asAdded)
        XCTAssertEqual(CopyVariant(), first.variant)
        XCTAssertFalse(first.variant.chosen)
        XCTAssertEqual(.reverseHolo, second.variant.finish)
        XCTAssertTrue(second.variant.finishChosen)
        // Edition and condition are still the defaults, and say so.
        XCTAssertFalse(second.variant.editionChosen || second.variant.conditionChosen)
        XCTAssertEqual(.unlimited, second.variant.edition)
        XCTAssertEqual(.nearMint, second.variant.condition)
    }

    func testHistoryKeepsOnlyTheNewestDecisions() {
        var tray = ScanTray()
        for i in 0..<(ScanTray.maxUndo + 5) { tray = tray.record(added(ref("001"), copyId: Int64(i))) }
        XCTAssertEqual(ScanTray.maxUndo, tray.history.count)
        XCTAssertEqual(5, tray.history.first?.asAdded?.copyId)
        XCTAssertEqual(ScanTray.maxUndo + 5, tray.scanned)
    }

    func testAFailedSaveIsShownWithoutTouchingTheHistoryAndClearedByTheNextDecision() throws {
        let added1 = ScanTray().record(added(ref("001"), copyId: 11))
        let failed = added1.failed(ref("002"))
        XCTAssertEqual(ref("002"), failed.failed)
        XCTAssertEqual(added1.history, failed.history)
        XCTAssertEqual(1, failed.scanned)
        XCTAssertEqual(added1.decisions, failed.decisions)
        XCTAssertNil(failed.record(added(ref("002"), copyId: 12)).failed)
        XCTAssertNil(try XCTUnwrap(failed.undo()).tray.failed)
    }

    func testHitBelongsToItsDecisionSoASecondCopyDoesNotShowTheFirstOnesHit() {
        let first = LastScan.Added(card: ref("001"), copyId: 1, wishlistFound: true, decision: 7)
        XCTAssertEqual(first, hitFor(.added(first), decision: 7))
        // The camera decided a second copy of the same print; its copy is still being saved.
        XCTAssertNil(hitFor(.added(first), decision: 8))
        XCTAssertNil(hitFor(.added(LastScan.Added(card: ref("001"), copyId: 2)), decision: 0))
        XCTAssertNil(hitFor(.queued(LastScan.Queued(card: ref("001"), reason: .numberNotRead, itemId: 3)), decision: 7))
    }

    func testAScannedCardStartsWithItsOnlyFinishOtherwiseTheDefaults() {
        // #143: a holo-only card is added as holo; unknown or several finishes keep Normal.
        XCTAssertEqual(.holo, CopyVariant.scanDefault(for: ScanSamples.charizard).finish)
        XCTAssertFalse(CopyVariant.scanDefault(for: ScanSamples.charizard).chosen)
        XCTAssertEqual(.normal, CopyVariant.scanDefault(for: ScanSamples.pikachu).finish)
    }
}
