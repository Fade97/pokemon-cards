// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// A copy `ScanRepository.addHit` made: its row id, and whether it was the first copy of a wanted print (#162).
struct ScanHit: Sendable, Equatable {
    var copyId: Int64
    var wishlistFound: Bool
}

/// Writes confident live-scan hits into All Cards, and into the scan target collection if the user chose one (#139).
/// Port of android `data/scan/ScanRepository.kt`.
///
/// Each hit is its own copy with the copy defaults (DESIGN.md, Recognition): finish and edition can't be told
/// reliably from a photo, and merging into an existing copy would make Undo and later edits touch copies the user
/// added by hand. A card printed in a single finish gets that finish (`Printings.onlyFinish`, #143).
final class ScanRepository: Sendable {
    private let database: AppDatabase
    private let clock: @Sendable () -> Instant

    init(database: AppDatabase, clock: @escaping @Sendable () -> Instant = { Instant.now() }) {
        self.database = database
        self.clock = clock
    }

    /// Kotlin `CopyDefaults.finishFor`: the only finish the card was printed in, else `.normal`. Unknown printings and
    /// cards printed in several finishes keep `.normal`; the user can change it either way.
    static func defaultFinish(for card: RefCard) -> Finish {
        card.printings.flatMap { Printings.ofKeys($0) }?.onlyFinish ?? .normal
    }

    /// Adds one copy of `card`, also to the custom collection `targetUuid` when it still exists (`ScanTarget`);
    /// returns its row id for `undo`.
    @discardableResult
    func addFromScan(_ card: RefCard, targetUuid: String? = nil) async throws -> Int64 {
        let now = clock()
        return try await database.write { try Self.addFromScan(card, targetUuid: targetUuid, now: now, in: $0) }
    }

    /// `addFromScan`, and whether the copy found a wishlist entry (#162): the print was wanted and not owned before.
    /// With a `sessionId` the copy goes into that session's ledger, for its receipt (#163).
    @discardableResult
    func addHit(_ card: RefCard, targetUuid: String? = nil, sessionId: String? = nil) async throws -> ScanHit {
        let now = clock()
        return try await database.write { db in
            let found = try WishlistDao(db).isOpenWish(cardId: card.cardId, language: card.lang)
            let id = try Self.addFromScan(card, targetUuid: targetUuid, now: now, in: db)
            if let sessionId {
                try ScanSessionDao(db).insert(ScanSessionCopyEntity(copyId: id, sessionId: sessionId, addedAt: now))
            }
            return ScanHit(copyId: id, wishlistFound: found)
        }
    }

    /// Sets the finish, edition and condition the user chose for a copy added by `addFromScan`. Touches only that
    /// copy; false if it is gone.
    @discardableResult
    func setVariant(copyId: Int64, finish: Finish, edition: Edition, condition: Condition) async throws -> Bool {
        let now = clock()
        return try await database.write { db in
            let copies = CopyDao(db)
            guard var copy = try copies.byId(copyId) else { return false }
            copy.finish = finish
            copy.edition = edition
            copy.condition = condition
            copy.updatedAt = now
            try copies.update(copy)
            return true
        }
    }

    /// Removes a copy added by `addFromScan` (and with it its collection membership); false if it is already gone.
    @discardableResult
    func undo(copyId: Int64) async throws -> Bool {
        try await database.write { try CopyDao($0).deleteById(copyId) > 0 }
    }

    private static func addFromScan(_ card: RefCard, targetUuid: String?, now: Instant, in db: Database) throws -> Int64 {
        try ScanCatalog.ensure([card], in: db)
        let id = try CopyDao(db).insert(OwnedCopyEntity(
            cardId: card.cardId,
            cardLanguage: card.lang,
            finish: defaultFinish(for: card),
            edition: .unlimited,
            condition: .nearMint,
            createdAt: now
        ))
        try ScanTarget.addCopy(id, to: targetUuid, in: db)
        return id
    }
}
