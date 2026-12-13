// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of `PackWaitTest.kt`.
final class PackWaitTests: XCTestCase {
    func testDownloadsAddUp() {
        let sync = PackSyncState(running: true, progress: [
            "en": .downloading(done: 10, total: 100),
            "de": .downloading(done: 5, total: 50),
            "fr": .downloading(done: 1, total: 1), // not chosen, e.g. an update
        ])
        XCTAssertEqual(.downloading(done: 15, total: 150), PackWait.of(pending: ["en", "de"], sync: sync, mobileData: false))
    }

    func testInstallingAfterTheDownload() {
        let sync = PackSyncState(running: true, progress: ["en": .installing])
        XCTAssertEqual(.installing, PackWait.of(pending: ["en"], sync: sync, mobileData: false))
    }

    func testARunningSyncWithoutProgressIsStarting() {
        XCTAssertEqual(.downloading(done: 0, total: 0), PackWait.of(pending: ["en"], sync: PackSyncState(running: true), mobileData: false))
    }

    func testNoSyncWaitsForTheRightNetwork() {
        XCTAssertEqual(.waiting(wifiOnly: true), PackWait.of(pending: ["en"], sync: PackSyncState(), mobileData: false))
        XCTAssertEqual(.waiting(wifiOnly: false), PackWait.of(pending: ["en"], sync: PackSyncState(), mobileData: true))
        // A sync that stopped halfway keeps its last progress; it is waiting again, not downloading.
        let stopped = PackSyncState(progress: ["en": .downloading(done: 10, total: 100)], error: "network error")
        XCTAssertEqual(.waiting(wifiOnly: true), PackWait.of(pending: ["en"], sync: stopped, mobileData: false))
    }

    func testASyncThatFailedForGoodLeavesTheNormalMessage() {
        let sync = PackSyncState(progress: ["en": .failed(reason: "bad checksum")], error: "bad checksum", failed: true)
        XCTAssertNil(PackWait.of(pending: ["en"], sync: sync, mobileData: false))
        // Also when no language is marked, e.g. the model or the catalog failed.
        XCTAssertNil(PackWait.of(pending: ["en"], sync: PackSyncState(error: "bad catalog", failed: true), mobileData: false))
    }

    func testANetworkErrorWaitsForTheRetry() {
        let sync = PackSyncState(progress: ["en": .failed(reason: "timeout")], error: "timeout")
        XCTAssertEqual(.waiting(wifiOnly: true), PackWait.of(pending: ["en"], sync: sync, mobileData: false))
    }

    func testNothingPendingIsNoWait() {
        XCTAssertNil(PackWait.of(pending: [], sync: PackSyncState(running: true), mobileData: false))
    }
}

/// Port of `SessionReceiptTest.kt`.
final class SessionReceiptTests: XCTestCase {
    private let sv151 = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165,
                                      region: .international)
    private var nextId: Int64 = 1

    private func copy(_ localId: String, language: String = "en", quantity: Int = 1, finish: Finish = .normal) -> CopyWithCard {
        defer { nextId += 1 }
        return CopyWithCard(
            copy: OwnedCopyEntity(id: nextId, cardId: "sv03.5-\(localId)", cardLanguage: language, quantity: quantity,
                                  finish: finish, createdAt: .epoch),
            card: CardEntity(id: "sv03.5-\(localId)", setId: "sv03.5", localId: localId, name: "Card \(localId)", language: language),
            set: sv151
        )
    }

    private static let nov17 = Instant(epochMilliseconds: 1_794_880_800_000) // 2026-11-17T02:00:00Z
    private static let nov18 = Instant(epochMilliseconds: 1_794_967_200_000) // 2026-11-18T02:00:00Z

    private func price(_ cardId: String, _ minor: Int64, date: Instant = nov17) -> CachedPriceEntity {
        CachedPriceEntity(cardId: cardId, source: .cardmarket, variant: .normal, currency: "EUR", trend: minor, low: nil,
                          avg: nil, priceDate: date, fetchedAt: .epoch)
    }

    private var prices: [String: [CachedPriceEntity]] {
        ["sv03.5-006": [price("sv03.5-006", 4000, date: Self.nov18)], "sv03.5-025": [price("sv03.5-025", 120)]]
    }

    func testReceiptValuesLikeTheCollectionAndNamesTheBestFind() throws {
        let session = [copy("025", quantity: 2), copy("006"), copy("099")]
        let receipt = SessionReceipt.build(session: session, before: [], pricesByCard: prices, source: .cardmarket)

        XCTAssertEqual(4, receipt.cards)
        XCTAssertEqual(CollectionValue(amountMinor: 4240, source: .cardmarket, unpricedCopies: 1, pricedCopies: 3), receipt.value)
        // The same total Collections shows for these copies.
        XCTAssertEqual(PriceSelection.total(session.map(\.copy), pricesByCard: prices, source: .cardmarket), receipt.value)
        XCTAssertEqual("006", try XCTUnwrap(receipt.bestFind).card.localId)
        XCTAssertEqual(Self.nov17, receipt.priceDate) // the oldest of its quotes
        // Most valuable first, the unpriced print last; two copies of one print are one line.
        XCTAssertEqual(["006", "025", "099"], receipt.lines.map(\.card.localId))
        XCTAssertEqual([1, 2, 1], receipt.lines.map(\.copies))
        XCTAssertNil(receipt.lines.last?.quote)
    }

    func testNewSlotsCountOnlyNumbersNobodyOwnedBeforeAcrossLanguages() {
        // 006 was owned in German before; 025 twice this session is one slot; 6 and 006 are the same number.
        let session = [copy("006"), copy("025"), copy("025", language: "de"), copy("099")]
        let receipt = SessionReceipt.build(session: session, before: [SetNumber(setId: "sv03.5", localId: "6")],
                                           pricesByCard: prices, source: .cardmarket)
        XCTAssertEqual(2, receipt.newSlots)
        XCTAssertEqual(1, receipt.sets)
    }

    func testTcgplayerReceiptNeverValuesAGermanCopyInUsd() {
        var usd = price("sv03.5-025", 120)
        usd.source = .tcgplayer
        usd.currency = "USD"
        let receipt = SessionReceipt.build(session: [copy("025", language: "de")], before: [],
                                           pricesByCard: ["sv03.5-025": [usd]], source: .tcgplayer)
        XCTAssertEqual(0, receipt.value.pricedCopies)
        XCTAssertEqual(1, receipt.value.unpricedCopies)
        XCTAssertNil(receipt.bestFind)
    }

    func testAnEmptySessionIsEmpty() {
        XCTAssertTrue(SessionReceipt.build(session: [], before: [], pricesByCard: prices, source: .cardmarket).isEmpty)
    }
}

/// Port of `FirstGoalTest.kt`.
final class FirstGoalTests: XCTestCase {
    private let value = CollectionValue(amountMinor: 4820, source: .cardmarket, unpricedCopies: 1, pricedCopies: 9)

    func testCountsUpFromWhereAnEarlierSessionStopped() {
        XCTAssertEqual(.progress(cards: 0), FirstGoal.state(cardsAtStart: 0, cardsNow: 0, reachedHere: false, value: value))
        XCTAssertEqual(.progress(cards: 7), FirstGoal.state(cardsAtStart: 3, cardsNow: 7, reachedHere: false, value: value))
    }

    func testReachingTheTargetShowsTheValueAndUndoDoesNotTakeTheRewardBack() {
        XCTAssertEqual(.reached(value: value), FirstGoal.state(cardsAtStart: 8, cardsNow: 10, reachedHere: false, value: value))
        // A quantity of 3 can jump past it.
        XCTAssertEqual(.reached(value: value), FirstGoal.state(cardsAtStart: 8, cardsNow: 11, reachedHere: false, value: value))
        XCTAssertEqual(.reached(value: value), FirstGoal.state(cardsAtStart: 8, cardsNow: 9, reachedHere: true, value: value))
    }

    func testACollectionAlreadyPastTheTargetNeverShowsIt() {
        XCTAssertNil(FirstGoal.state(cardsAtStart: FirstGoal.target, cardsNow: 12, reachedHere: false, value: value))
        XCTAssertNil(FirstGoal.state(cardsAtStart: 250, cardsNow: 250, reachedHere: true, value: value))
    }
}

/// The Scan screen's built texts.
final class ScanLabelsTests: XCTestCase {
    func testSessionValueNeverSaysZeroAndNamesItsMarketAndDate() {
        let none = CollectionValue(amountMinor: 0, source: .cardmarket, unpricedCopies: 3, pricedCopies: 0)
        XCTAssertEqual(["3 without a EUR price"], ScanLabels.sessionValue(none, date: nil))
        XCTAssertNil(ScanLabels.sessionValue(.empty(.cardmarket), date: nil))
        let some = CollectionValue(amountMinor: 4820, source: .cardmarket, unpricedCopies: 1, pricedCopies: 2)
        let parts = ScanLabels.sessionValue(some, date: ScanSamples.priceDate)
        XCTAssertEqual(3, parts?.count)
        XCTAssertEqual("€48.20", parts?.first)
        XCTAssertTrue(parts?[1].hasPrefix("Cardmarket trend, all languages, oldest price") == true, parts?[1] ?? "")
    }

    func testSessionCountShowsTheQueuedPartOnlyWhenAny() {
        var tray = ScanTray().record(.added(LastScan.Added(card: ScanSamples.pikachu, copyId: 1)))
        XCTAssertEqual(["1 added this session"], ScanLabels.sessionCount(tray))
        tray = tray.record(.queued(LastScan.Queued(card: ScanSamples.bulbasaur, reason: .similarCards, itemId: 2)))
        XCTAssertEqual(["1 added this session", "1 needs checking"], ScanLabels.sessionCount(tray))
    }

    func testRevealThresholdInTheMarketsCurrency() {
        XCTAssertEqual("€20", ScanLabels.revealThreshold(.cardmarket))
        XCTAssertEqual("$20", ScanLabels.revealThreshold(.tcgplayer))
    }

    func testPriceSourceFollowsTheChoiceOrTheRegion() {
        XCTAssertEqual(.tcgplayer, ScanLabels.priceSource(.tcgplayer))
        XCTAssertEqual(.cardmarket, ScanLabels.priceSource(.auto, locale: Locale(identifier: "de_DE")))
        XCTAssertEqual(.tcgplayer, ScanLabels.priceSource(.auto, locale: Locale(identifier: "en_US")))
    }
}
