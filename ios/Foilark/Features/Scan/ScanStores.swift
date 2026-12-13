// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

// What the Scan screen reads and writes, as small protocols: the platform layer (GRDB repositories in `AppContainer`)
// conforms its stores to them, previews and tests use fakes. Every slot is optional; a missing one turns its part of
// the screen off (no review count, no target chip choices, a decision that can't be saved says so) instead of failing.

/// A copy `ScanSessionStore.addHit` made: its row id, and whether it was the first copy of a wanted print (Android
/// `ScanHit`).
struct ScanHit: Equatable, Sendable {
    var copyId: Int64
    var wishlistFound: Bool
}

/// The live scan's writes into the collection and the session ledger (Android `ScanRepository` and `ScanSessionDao`).
protocol ScanSessionStore: Sendable {
    /// Adds one copy of `card` with the scan defaults (`CopyDefaults`, a single-finish card gets its finish), also to the
    /// custom collection `targetUuid` while it exists (`ScanTarget`), records it in session `sessionId`'s ledger and
    /// says whether it found a wishlist entry. One transaction.
    func addHit(card: RefCard, targetUuid: String?, sessionId: String) async throws -> ScanHit

    /// Sets the finish, edition and condition the user chose for a copy `addHit` made; false if it is gone.
    func setVariant(copyId: Int64, finish: Finish, edition: Edition, condition: Condition) async throws -> Bool

    /// Removes a copy `addHit` made (and its collection memberships); false if it is already gone.
    func undo(copyId: Int64) async throws -> Bool

    /// The session's copies that still exist, newest first (`ScanSessionDao.observeSession`).
    func observeSession(_ sessionId: String) -> AsyncStream<[CopyWithCard]>

    /// Set numbers in `setIds` owned through copies the session did not add: the slots filled before (#163).
    func otherNumbersInSets(sessionId: String, setIds: [String]) async throws -> [SetNumber]

    /// Copies in the collection, quantities included (`CopyDao.observeCardCount`), for the first-run goal (#174).
    func observeCardCount() -> AsyncStream<Int>

    /// Every owned copy, for the value of the first-run goal.
    func allCopies() async throws -> [OwnedCopyEntity]
}

/// The review queue as the Scan screen uses it (Android `ReviewQueueRepository`).
protocol ScanReviewQueueStore: Sendable {
    /// Number of items waiting.
    func observeCount() -> AsyncStream<Int>

    /// Queues an unsure scan: `cropJpeg` is the rectified card, `candidates` the matches best first (the first three
    /// distinct ones are kept), `numberRead` the collector number as read. Returns the item id.
    func enqueue(cropJpeg: Data, candidates: [Match], numberRead: String?, reason: ReviewReason, checkVariant: Bool) async throws -> Int64

    /// Removes an item and its crop: Undo of a queued scan. False if it is gone (the same call as
    /// `ReviewRepository.discard`, so one queue store serves both screens).
    @discardableResult
    func discard(itemId: Int64) async throws -> Bool
}

/// Set milestones (#169, Android `MilestoneRepository`).
protocol ScanMilestoneStore: Sendable {
    /// Marks milestones reached before #169 as celebrated, once.
    func seed() async throws
    /// The milestone a new copy in `setId` / `language` reached and that was not celebrated yet; marks it celebrated.
    func celebrate(setId: String, language: String) async throws -> Milestone?
}

/// Scan contributions (#14, Android `ContributionRepository`).
protocol ScanContributionStore: Sendable {
    /// Queues the crop of an auto-added card for the open dataset when the user contributes; nil when not.
    func contribute(cardId: String, language: String, jpeg: Data) async throws -> Int64?
    /// Takes a queued crop back (an undone scan was a wrong match).
    func withdraw(id: Int64) async throws
}

/// The Scan screen's data services; any of them may be missing.
struct ScanServices: Sendable {
    var scans: (any ScanSessionStore)? = nil
    var reviewQueue: (any ScanReviewQueueStore)? = nil
    /// Custom collections for the "Scanning into" chip (#139).
    var collections: (any CollectionStore)? = nil
    var prices: (any PriceRepository)? = nil
    var milestones: (any ScanMilestoneStore)? = nil
    var contributions: (any ScanContributionStore)? = nil

    static let none = ScanServices()
}

private struct ScanServicesKey: EnvironmentKey {
    static let defaultValue: ScanServices? = nil
}

extension EnvironmentValues {
    /// Overrides the Scan screen's services (previews, tests). Unset, the screen asks `AppContainer`.
    var scanServices: ScanServices? {
        get { self[ScanServicesKey.self] }
        set { self[ScanServicesKey.self] = newValue }
    }
}

extension AppContainer {
    /// The services of the app, from whichever slots implement the Scan protocols.
    var scanServices: ScanServices {
        ScanServices(
            scans: collections as? any ScanSessionStore,
            // The same queue Review works through (`ReviewRepository`), when its store also takes scans.
            reviewQueue: (resolvedReviewRepository as? any ScanReviewQueueStore)
                ?? (collections as? any ScanReviewQueueStore) ?? (contributions as? any ScanReviewQueueStore),
            collections: collections as? any CollectionStore,
            prices: prices as? any PriceRepository,
            milestones: collections as? any ScanMilestoneStore,
            contributions: contributions as? any ScanContributionStore
        )
    }

    /// The main market (`AppContainer.primaryPriceSource`): the user's choice, or the region's market.
    var scanPriceSource: PriceSource { ScanLabels.priceSource(settings.priceSource) }
}
