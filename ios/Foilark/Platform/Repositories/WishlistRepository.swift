// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The wishlist (#134): wanted prints, not copies. A wanted print is "found" once the user owns a copy of it and stays
/// listed until removed. Android keeps these calls in `CollectionRepository` over `WishlistDao` (`data/db/Wishlist.kt`);
/// here they have their own type so the wishlist screen and the card detail's heart need nothing else. The rules are
/// FoilarkCore's `WishlistRules`; the SQL implements them.
final class WishlistRepository: Sendable {
    private let database: AppDatabase
    private let clock: @Sendable () -> Instant

    init(database: AppDatabase, clock: @escaping @Sendable () -> Instant = { Instant.now() }) {
        self.database = database
        self.clock = clock
    }

    /// Still wanted entries first, then found ones; newest first within each (`WishlistRules.ordered`).
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { database.observeWishlist() }

    /// Entries the user has no copy of yet: the wishlist row's count.
    func observeOpenCount() -> AsyncStream<Int> { database.observeWishlistOpenCount() }

    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> {
        database.observeIsWanted(cardId: print.id, language: print.language)
    }

    func isWanted(_ print: CardKey) async throws -> Bool {
        try await database.read { try WishlistDao($0).isWanted(cardId: print.id, language: print.language) }
    }

    /// On the wishlist and not owned yet: a copy of this print now would be "found" (#162).
    func isOpenWish(_ print: CardKey) async throws -> Bool {
        try await database.read { try WishlistDao($0).isOpenWish(cardId: print.id, language: print.language) }
    }

    /// Puts a print on the wishlist; nothing changes when it is there already (unique index, IGNORE). No copy is made.
    /// The print must be in the catalog (the row is a foreign key to `cards`).
    func add(_ print: CardKey) async throws {
        let wanted = WantedCardEntity(cardId: print.id, cardLanguage: print.language, createdAt: clock())
        try await database.write { try WishlistDao($0).insert(wanted) }
    }

    func remove(_ print: CardKey) async throws {
        try await database.write { try WishlistDao($0).delete(cardId: print.id, language: print.language) }
    }

    /// The card detail's heart: adds the print when it isn't wanted, removes it when it is; returns whether it is
    /// wanted now. One transaction, so a double tap can't add it twice or leave it half toggled.
    @discardableResult
    func toggle(_ print: CardKey) async throws -> Bool {
        let now = clock()
        return try await database.write { db in
            let dao = WishlistDao(db)
            if try dao.isWanted(cardId: print.id, language: print.language) {
                try dao.delete(cardId: print.id, language: print.language)
                return false
            }
            try dao.insert(WantedCardEntity(cardId: print.id, cardLanguage: print.language, createdAt: now))
            return true
        }
    }
}
