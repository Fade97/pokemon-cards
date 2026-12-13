// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/*
 * The rules of android `data/collections/CollectionRepository.kt`, `data/db/Daos.kt` (set completion SQL),
 * `data/db/Wishlist.kt` (wishlist SQL) and `data/scan/ScanTarget.kt`, without Room. The Kotlin repository mixes them
 * with database writes; here they are plain functions the GRDB store (Wave B) calls, so both platforms decide alike.
 */

extension OwnedCopyEntity {
    /// The copy as `saveCopy` stores it: at least one card, either raw (condition) or graded (grader + trimmed grade),
    /// never both, and no purchase currency without a purchase price.
    public func normalized() -> OwnedCopyEntity {
        var out = self
        let graded = grader != nil
        out.quantity = max(quantity, 1)
        out.condition = graded ? nil : condition
        out.grade = graded ? grade.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty } : nil
        out.purchaseCurrency = purchasePriceCents == nil ? nil : purchaseCurrency
        return out
    }

    /// The copy `saveCopy` writes: normalized; a new copy (id 0) gets `createdAt` and `updatedAt` = now, an edited one
    /// only `updatedAt`.
    public func forSave(now: Instant) -> OwnedCopyEntity {
        var out = normalized()
        if out.id == 0 { out.createdAt = now }
        out.updatedAt = now
        return out
    }
}

extension CollectionEntity {
    /// A new custom collection as `createCollection` makes it: trimmed name, blank description is none.
    public static func newCustom(name: String, description: String?, now: Instant, uuid: String = newUUID()) -> CollectionEntity {
        CollectionEntity(
            uuid: uuid,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            kind: .custom,
            updatedAt: now
        )
    }

    /// `updateCollection`: renamed, re-described and with a new cover (a copy uuid, or nil for the automatic cover).
    public func updated(name: String, description: String?, coverCopyUuid: String?, now: Instant) -> CollectionEntity {
        var out = self
        out.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        out.description = description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        out.coverCopyUuid = coverCopyUuid
        out.updatedAt = now
        return out
    }

    /// Only custom collections can be deleted; their copies stay in All Cards.
    public var isDeletable: Bool { kind == .custom }
}

public enum CollectionRules {
    /// Set collections (`CopyDao.observeSetCompletion`): every set with at least one owned copy in `languages`
    /// (nil = every language the user owns), with the number of distinct collector numbers owned. EN/DE/FR prints of
    /// the same number count once (distinct printed `localId`, as the SQL counts). International sets come before JP
    /// sets, then by name. Wanted cards are not copies and count nowhere.
    public static func setCompletion(_ copies: [CopyWithCard], languages: Set<String>?) -> [SetCompletion] {
        let inFilter = copies.filter { languages?.contains($0.card.language) ?? true }
        let bySet = groupedInOrder(inFilter) { $0.set.id }
        return bySet.values.map { group in
            let set = group[0].set
            return SetCompletion(
                setId: set.id,
                name: set.name,
                region: set.region,
                printedTotal: set.printedTotal,
                ownedNumbers: Set(group.map(\.card.localId)).count,
                copies: group.reduce(0) { $0 + $1.copy.quantity }
            )
        }
        .sorted { a, b in
            if a.region != b.region { return a.region.rawValue < b.region.rawValue }
            return (binaryCompare(a.name, b.name) ?? 0) < 0
        }
    }

    /// Languages the user owns copies in, for the language filter, sorted.
    public static func ownedLanguages(_ copies: [OwnedCopyEntity]) -> [String] {
        Array(Set(copies.map(\.cardLanguage))).sorted()
    }

    /// The All Cards order and every copy list's order: newest first, then by row id descending.
    public static func newestFirst(_ a: OwnedCopyEntity, _ b: OwnedCopyEntity) -> Bool {
        a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.id > b.id
    }

    /// The card detail's print (`observeCardDetail`): the requested language from the catalog, else from a copy, else
    /// any catalog print, else any copy's card; nil when neither knows the card.
    public static func cardDetailPrint(language: String, prints: [CardEntity], copies: [CopyWithCard]) -> CardEntity? {
        prints.first { $0.language == language }
            ?? copies.first { $0.card.language == language }?.card
            ?? prints.first
            ?? copies.first?.card
    }
}

/// The wishlist (#134). A wanted print is "found" once the user owns a copy of it; it stays listed until removed.
public enum WishlistRules {
    /// `WishlistDao.observeWishlist` order: still wanted entries first, then found ones; newest first within each.
    public static func ordered(_ entries: [WantedWithCard]) -> [WantedWithCard] {
        entries.sorted { a, b in
            if a.found != b.found { return !a.found }
            if a.wanted.createdAt != b.wanted.createdAt { return a.wanted.createdAt > b.wanted.createdAt }
            return a.wanted.id > b.wanted.id
        }
    }

    /// Entries the user owns no copy of yet: the wishlist row's count.
    public static func openCount(_ wanted: [WantedCardEntity], ownedPrints: Set<CardKey>) -> Int {
        wanted.filter { !ownedPrints.contains($0.cardKey) }.count
    }

    /// On the wishlist and not owned yet: a copy of this print now would be "found" (#162).
    public static func isOpenWish(_ print: CardKey, wanted: [WantedCardEntity], ownedPrints: Set<CardKey>) -> Bool {
        wanted.contains { $0.cardKey == print } && !ownedPrints.contains(print)
    }

    /// Adding a print that is on the list already changes nothing (unique index, insert IGNORE).
    public static func shouldInsert(_ print: CardKey, into wanted: [WantedCardEntity]) -> Bool {
        !wanted.contains { $0.cardKey == print }
    }
}

/// The custom collection scans go into besides All Cards (#139), by its uuid: it stays right across backup imports,
/// which keep uuids but not row ids. Port of android `data/scan/ScanTarget.kt`.
public enum ScanTarget {
    /// The collection for a scan target setting: nil, an unknown uuid (the collection was deleted) or a collection
    /// that isn't custom all mean All Cards only.
    public static func resolve(_ uuid: String?, lookup: (String) -> CollectionEntity?) -> CollectionEntity? {
        guard let uuid, let collection = lookup(uuid), collection.kind == .custom else { return nil }
        return collection
    }

    /// Async variant for a store lookup.
    public static func resolve(_ uuid: String?, lookup: (String) async throws -> CollectionEntity?) async rethrows -> CollectionEntity? {
        guard let uuid, let collection = try await lookup(uuid), collection.kind == .custom else { return nil }
        return collection
    }

    /// What `ScanTargetChoice.choose` stores: the collection's uuid when it exists and is custom, else nil (All Cards).
    public static func settingFor(_ collection: CollectionEntity?) -> String? {
        guard let collection, collection.kind == .custom else { return nil }
        return collection.uuid
    }

    /// While observing: the setting goes back to All Cards once its collection is gone or no longer custom, so the
    /// chip never names a collection that is gone. True when the stored `uuid` must be cleared.
    public static func shouldClear(uuid: String?, resolved: CollectionEntity?) -> Bool {
        uuid != nil && resolved == nil
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
