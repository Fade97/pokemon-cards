// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

// `ReviewItem`, `ReviewCandidate`, `PickedCandidate` and `ConfirmedReview` are the review screen's types
// (`Features/Review/ReviewRepository.swift`); this repository is its `ReviewRepository`.

/// The scan target as the review queue reads it (#139): the chosen collection and its uuid, from `ScanTargetChoice`
/// on the main actor. Nil target source: All Cards only.
struct ReviewScanTarget: Sendable {
    let observe: @Sendable () -> AsyncStream<CollectionEntity?>
    let uuid: @Sendable () async -> String?

    @MainActor
    init(_ choice: ScanTargetChoice) {
        observe = {
            AsyncStream { continuation in
                let task = Task { @MainActor in
                    for await target in choice.observe() { continuation.yield(target) }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        uuid = { await choice.uuid }
    }
}

/// Why a review queue call was refused (Kotlin `require` / `NoSuchElementException`).
enum ReviewQueueError: Error, Equatable {
    /// `enqueue` without a candidate.
    case noCandidates
    /// `confirm` with a quantity below 1.
    case invalidQuantity(Int)
    /// The item was confirmed or discarded meanwhile (Kotlin `NoSuchElementException`).
    case itemGone(Int64)
    /// The item has no candidate at that rank (Kotlin `IllegalArgumentException`).
    case unknownCandidate(itemId: Int64, rank: Int)
}

/// The review queue (#9): unsure live scans, persisted in the database with their crop as a JPEG under
/// `<filesDir>/review/`. Live scanning never waits for the user; these items do. Port of android
/// `data/scan/ReviewQueueRepository.kt`.
final class ReviewQueueRepository: ReviewRepository, Sendable {
    static let maxCandidates = 3
    /// The rank of a card picked by hand: after every pipeline candidate.
    static let pickedRank = maxCandidates
    static let cropDirectory = "review"

    private let database: AppDatabase
    /// The app's files directory (Application Support); crop paths are stored relative to it.
    private let filesDir: URL
    private let clock: @Sendable () -> Instant
    private let scanTarget: ReviewScanTarget?

    init(
        database: AppDatabase, filesDir: URL, scanTarget: ReviewScanTarget? = nil,
        clock: @escaping @Sendable () -> Instant = { Instant.now() }
    ) {
        self.database = database
        self.filesDir = filesDir
        self.scanTarget = scanTarget
        self.clock = clock
    }

    /// The collection Confirm adds a copy to besides All Cards (#139); nil is All Cards only.
    func observeScanTarget() -> AsyncStream<CollectionEntity?> {
        scanTarget?.observe() ?? AsyncStream { continuation in
            continuation.yield(nil)
            continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        }
    }

    /// The scan target's uuid at the moment the user confirms (#139).
    func scanTargetUuid() async -> String? { await scanTarget?.uuid() }

    /// Number of items waiting; every one of them is reachable in the review screen.
    func observeCount() -> AsyncStream<Int> { database.observeReviewCount() }

    /// Queues a scan: `cropJpeg` is the rectified card, `candidates` the pipeline's matches best first (the first
    /// `maxCandidates` distinct cards are kept). Returns the item id.
    @discardableResult
    func enqueue(
        cropJpeg: Data, candidates: [Match], reading: NumberReading?, reason: ReviewReason, checkVariant: Bool
    ) async throws -> Int64 {
        let numberRead = reading.map { r in r.total.map { "\(r.number)/\($0)" } ?? r.number }
        return try await enqueue(
            cropJpeg: cropJpeg, candidates: candidates, numberRead: numberRead, reason: reason, checkVariant: checkVariant
        )
    }

    /// `enqueue` with the collector number already as text (`"025/165"`), as the Scan screen holds it.
    @discardableResult
    func enqueue(
        cropJpeg: Data, candidates: [Match], numberRead: String?, reason: ReviewReason, checkVariant: Bool
    ) async throws -> Int64 {
        var seen = Set<String>()
        let picks = Array(candidates.filter { seen.insert($0.card.key).inserted }.prefix(Self.maxCandidates))
        guard !picks.isEmpty else { throw ReviewQueueError.noCandidates }
        let uuid = UUID().uuidString.lowercased()
        let relative = "\(Self.cropDirectory)/\(uuid).jpg"
        let file = filesDir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try cropJpeg.write(to: file, options: .atomic)
        let now = clock()
        do {
            return try await database.write { db in
                try ScanCatalog.ensure(picks.map(\.card), in: db)
                let dao = ReviewDao(db)
                let id = try dao.insertItem(ReviewItemEntity(
                    uuid: uuid, cropPath: relative, numberRead: numberRead, reason: reason, checkVariant: checkVariant,
                    createdAt: now
                ))
                try dao.insertCandidates(picks.enumerated().map { rank, match in
                    ReviewCandidateEntity(
                        itemId: id, rank: rank, cardId: match.card.cardId, cardLanguage: match.card.lang,
                        similarity: match.similarity
                    )
                })
                return id
            }
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// The queue, front first.
    func observeItems() -> AsyncStream<[ReviewItem]> {
        let filesDir = self.filesDir
        return database.observe { db in
            let dao = ReviewDao(db)
            let byItem = Dictionary(grouping: try dao.candidatesWithCards(), by: \.itemId)
            return try dao.items().map { item in
                ReviewItem(
                    entity: item,
                    cropURL: filesDir.appendingPathComponent(item.cropPath),
                    candidates: (byItem[item.id] ?? []).map {
                        ReviewCandidate(rank: $0.rank, similarity: $0.similarity, card: $0.card, set: $0.set)
                    }
                )
            }
        }
    }

    /// Adds the candidate at `rank` as an owned copy with the user's variant, condition and quantity, and removes the
    /// item. The copy also goes into the custom collection `targetUuid` when it still exists: the scan target chosen
    /// when the user confirms, not when the card was queued (#139). One transaction, so a crash can't leave both the
    /// copy and the item (a later confirm would double it). Returns what was changed, for `undoConfirm`.
    @discardableResult
    func confirm(
        itemId: Int64, rank: Int, finish: Finish, edition: Edition, condition: Condition, quantity: Int,
        targetUuid: String? = nil
    ) async throws -> ConfirmedReview {
        guard quantity >= 1 else { throw ReviewQueueError.invalidQuantity(quantity) }
        let now = clock()
        let (copyId, item, candidates) = try await database.write { db -> (Int64, ReviewItemEntity, [ReviewCandidateEntity]) in
            let dao = ReviewDao(db)
            guard let item = try dao.item(itemId) else { throw ReviewQueueError.itemGone(itemId) }
            guard let candidate = try dao.candidate(itemId: itemId, rank: rank) else {
                throw ReviewQueueError.unknownCandidate(itemId: itemId, rank: rank)
            }
            let candidates = try dao.candidates(itemId: itemId)
            let id = try CopyDao(db).insert(OwnedCopyEntity(
                cardId: candidate.cardId, cardLanguage: candidate.cardLanguage, quantity: quantity, finish: finish,
                edition: edition, condition: condition, createdAt: now
            ))
            try ScanTarget.addCopy(id, to: targetUuid, in: db)
            try dao.delete(itemId)
            return (id, item, candidates)
        }
        let crop = cropFile(item)
        // Kept in memory, so Undo can put the item back with its picture and the caller can contribute it.
        let cropJpeg = try? Data(contentsOf: crop)
        try? FileManager.default.removeItem(at: crop)
        return ConfirmedReview(copyId: copyId, item: item, candidates: candidates, cropJpeg: cropJpeg)
    }

    /// Takes back a `confirm`: removes exactly the copy it added (its collection membership goes with it) and puts the
    /// item back where it was in the queue, with its candidates and crop. Nothing changes, and the result is false,
    /// when that copy is already gone (deleted elsewhere), so an Undo can never remove a different copy.
    @discardableResult
    func undoConfirm(_ confirmed: ConfirmedReview) async throws -> Bool {
        let crop = cropFile(confirmed.item)
        if let jpeg = confirmed.cropJpeg {
            try FileManager.default.createDirectory(at: crop.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: crop, options: .atomic)
        }
        let restored: Bool
        do {
            restored = try await database.write { db in
                if try CopyDao(db).deleteById(confirmed.copyId) == 0 { return false }
                let dao = ReviewDao(db)
                try dao.insertItem(confirmed.item)
                try dao.insertCandidates(confirmed.candidates)
                return true
            }
        } catch {
            if confirmed.cropJpeg != nil { try? FileManager.default.removeItem(at: crop) }
            throw error
        }
        if !restored, confirmed.cropJpeg != nil { try? FileManager.default.removeItem(at: crop) }
        return restored
    }

    /// The user found the right card in search because none of the matches was (#129): it becomes the item's hand
    /// pick at `pickedRank`, after the pipeline's candidates, and replaces an earlier pick. A card that already was a
    /// pipeline candidate moves there too (its similarity row goes), so the pick is stored and survives a lost draft
    /// (#140). Returns the rank and whether the item asks for a variant check, or nil when the item is gone. The card
    /// must be in the catalog (search only finds catalog cards).
    @discardableResult
    func pickCard(itemId: Int64, cardId: String, language: String) async throws -> PickedCandidate? {
        try await database.write { db in
            let dao = ReviewDao(db)
            guard let item = try dao.item(itemId) else { return nil }
            for candidate in try dao.candidates(itemId: itemId)
            where candidate.rank == Self.pickedRank || (candidate.cardId == cardId && candidate.cardLanguage == language) {
                try dao.deleteCandidate(itemId: itemId, rank: candidate.rank)
            }
            try dao.insertCandidates([ReviewCandidateEntity(
                itemId: itemId, rank: Self.pickedRank, cardId: cardId, cardLanguage: language,
                similarity: ReviewCandidateEntity.pickedByHand
            )])
            try dao.saveDraftRank(itemId, rank: Self.pickedRank)
            return PickedCandidate(rank: Self.pickedRank, checkVariant: item.checkVariant)
        }
    }

    /// Stores the user's choices for an item (#141), so leaving Review or a relaunch doesn't reset them. Nil means not
    /// picked. False if the item is gone.
    @discardableResult
    func saveDraft(
        itemId: Int64, rank: Int?, finish: Finish?, edition: Edition?, condition: Condition?, quantity: Int?
    ) async throws -> Bool {
        try await database.write {
            try ReviewDao($0).saveDraft(itemId, rank: rank, finish: finish, edition: edition, condition: condition, quantity: quantity) > 0
        }
    }

    /// Moves an item to the back of the queue; it stays reachable. False if it is gone.
    @discardableResult
    func skip(itemId: Int64) async throws -> Bool {
        let now = clock()
        return try await database.write { try ReviewDao($0).requeue(itemId, queuedAt: now) > 0 }
    }

    /// Drops an item that isn't a card worth keeping, with its crop. False if it is gone.
    @discardableResult
    func discard(itemId: Int64) async throws -> Bool {
        let item: ReviewItemEntity? = try await database.write { db in
            let dao = ReviewDao(db)
            guard let item = try dao.item(itemId), try dao.delete(itemId) > 0 else { return nil }
            return item
        }
        guard let item else { return false }
        try? FileManager.default.removeItem(at: cropFile(item))
        return true
    }

    /// The crop file of an item.
    func cropFile(_ item: ReviewItemEntity) -> URL { filesDir.appendingPathComponent(item.cropPath) }
}
