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

// `SessionReceiptTest.kt` is ported in `Repositories/SessionReceiptTests.swift`.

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
