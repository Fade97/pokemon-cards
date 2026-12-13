// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// A candidate of a review item with its catalog card and set (Android `ReviewCandidate`).
struct ReviewCandidate: Sendable, Hashable {
    var rank: Int
    var similarity: Float
    var card: CardEntity
    var set: CardSetEntity

    /// The user found this card in search; it has no similarity (`ReviewCandidateEntity.pickedByHand`).
    var isPickedByHand: Bool { similarity == ReviewCandidateEntity.pickedByHand }
}

/// A card the user picked by hand for a review item: its candidate `rank`, and the item's variant check. Android calls
/// it `PickedCard`; the name is taken here by the router's `PickedCard` (the pick on its way back from Search).
struct PickedCandidate: Sendable, Hashable {
    var rank: Int
    var checkVariant: Bool
}

/// A queued scan with its crop and its candidates, best first (Android `ReviewItem`, whose `cropFile` is `cropURL`).
struct ReviewItem: Sendable, Hashable, Identifiable {
    var entity: ReviewItemEntity
    var cropURL: URL
    var candidates: [ReviewCandidate]

    var id: Int64 { entity.id }
}

/// A confirmed review item: the copy it became (`copyId`) and everything the confirm removed, so
/// `ReviewRepository.undoConfirm` can put the item back as it was. `cropJpeg` is nil if the crop couldn't be read.
struct ConfirmedReview: Sendable, Hashable {
    var copyId: Int64
    var item: ReviewItemEntity
    var candidates: [ReviewCandidateEntity]
    var cropJpeg: Data?
}

/// The review queue (#9) as the screen reads and writes it: Android `ReviewQueueRepository` plus the scan target
/// (`AppContainer.scanTarget`). The GRDB implementation lives with the other repositories of the platform layer; the
/// screen and its tests only see this protocol. Streams emit the current value first and again after every change.
protocol ReviewRepository: Sendable {
    /// The queue, front first (`observeItems`).
    func observeItems() -> AsyncStream<[ReviewItem]>

    /// Number of items waiting; the Scan screen's badge shows the same (`observeCount`).
    func observeCount() -> AsyncStream<Int>

    /// The custom collection Confirm adds a copy to besides All Cards: the scan target chosen now (#139); nil is
    /// All Cards only (`scanTarget.observe()`).
    func observeScanTarget() -> AsyncStream<CollectionEntity?>

    /// The scan target's uuid when the user confirms, not when the card was queued (#139) (`scanTarget.uuid`).
    func scanTargetUuid() async -> String?

    /// Adds the candidate at `rank` as an owned copy with the user's variant, condition and quantity, removes the item
    /// and puts the copy into the custom collection `targetUuid` when it still exists (`ScanTarget.addCopy`). One
    /// transaction, so a crash can't leave both the copy and the item. Returns what was changed, for `undoConfirm`.
    func confirm(
        itemId: Int64, rank: Int, finish: Finish, edition: Edition, condition: Condition, quantity: Int, targetUuid: String?
    ) async throws -> ConfirmedReview

    /// Takes back a `confirm`: removes exactly the copy it added and puts the item back where it was in the queue, with
    /// its candidates and crop. False, and nothing changes, when that copy is already gone.
    func undoConfirm(_ confirmed: ConfirmedReview) async throws -> Bool

    /// The user found the right card in search (#129): it becomes the item's hand pick at rank 3, after the pipeline's
    /// candidates, and replaces an earlier pick (`ReviewQueueRepository.pickCard`). Nil when the item is gone.
    func pickCard(itemId: Int64, cardId: String, language: String) async throws -> PickedCandidate?

    /// Stores the user's choices for an item (#141); nil is not picked. False if the item is gone.
    func saveDraft(
        itemId: Int64, rank: Int?, finish: Finish?, edition: Edition?, condition: Condition?, quantity: Int?
    ) async throws -> Bool

    /// Moves an item to the back of the queue; it stays reachable. False if it is gone.
    func skip(itemId: Int64) async throws -> Bool

    /// Drops an item that isn't a card worth keeping, with its crop. False if it is gone.
    func discard(itemId: Int64) async throws -> Bool

    /// Debug builds: fills the queue with sample scans (`DebugTools.addSampleReviewItems`).
    func addSampleItems() async throws
}

extension ReviewRepository {
    func addSampleItems() async throws {}
}

/// What Review sends to the open dataset (#14, #244): Android's `ContributionRepository` calls from `ReviewViewModel`.
/// `ContributionRepository` conforms through the platform layer.
protocol ReviewContributions: Sendable {
    /// Whether this build offers "Not a card" (#244): debug builds only.
    var collectsNotCards: Bool { get }

    /// Queues the crop of a confirmed scan when the user contributes; the queue id, or nil when contributing is off.
    func contribute(cardId: String, language: String, crop: Data, predicted: CardKey?) async throws -> Int64?

    /// Takes a queued contribution back, so an undone confirmation never reaches the dataset.
    func withdraw(id: Int64) async throws

    /// The scan shows no card at all (#244).
    func contributeNotCard(crop: Data, predicted: CardKey?) async throws -> Int64?
}

/// Contributing is off: nothing is queued (previews, tests, an app without the contributions service).
struct NoReviewContributions: ReviewContributions {
    var collectsNotCards = false

    func contribute(cardId: String, language: String, crop: Data, predicted: CardKey?) async throws -> Int64? { nil }
    func withdraw(id: Int64) async throws {}
    func contributeNotCard(crop: Data, predicted: CardKey?) async throws -> Int64? { nil }
}
