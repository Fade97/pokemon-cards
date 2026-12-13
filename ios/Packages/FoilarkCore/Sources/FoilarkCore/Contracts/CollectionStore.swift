// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The user's collection on this device: copies, custom collections, the wishlist and the catalog rows they point to.
/// Derived from android `CollectionRepository`, `BackupRepository`, `CatalogSource`, `CopyDao`, `CollectionDao` and
/// `WishlistDao`. Wave B implements it on GRDB with the Room schema; every rule that isn't storage lives in
/// `CollectionRules`, `WishlistRules`, `ScanTarget`, `buildSetSlots` and `BackupImportPlanner`, so implementations
/// only read and write.
///
/// Streams emit the current value first and again after every change (Kotlin `Flow` from Room); they finish when the
/// consumer stops iterating. Writes that touch several rows run in one transaction. Every write to a user row sets its
/// `updatedAt` (`OwnedCopyEntity.forSave`, `CollectionEntity.updated`).
public protocol CollectionStore: Sendable {
    // MARK: Copies

    /// The All Cards collection: every owned copy with its card and set, newest first (`CollectionRules.newestFirst`).
    func observeAllCopies() -> AsyncStream<[CopyWithCard]>

    /// Languages the user owns copies in, sorted.
    func observeOwnedLanguages() -> AsyncStream<[String]>

    /// Set collections in `languages` (nil = every owned language), as `CollectionRules.setCompletion` counts them.
    func observeSetCompletion(languages: Set<String>?) -> AsyncStream<[SetCompletion]>

    /// One set's grid (`SetDetail(set:catalogCards:copies:languages:)`); nil while the set is unknown.
    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?>

    /// Copies of one card in every language, newest first.
    func observeCopiesOfCard(cardId: String) -> AsyncStream<[CopyWithCard]>

    /// Every print of a card (one per language the catalog has), sorted by language.
    func observePrints(cardId: String) -> AsyncStream<[CardEntity]>

    /// Adds a copy (id 0) or saves an edited one (`OwnedCopyEntity.forSave`), and puts it into exactly
    /// `collectionIds`. Returns the row id.
    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64

    /// Deletes a copy and its own photo (`ImageCache.deleteScan`).
    func deleteCopy(id: Int64) async throws

    // MARK: Custom collections

    /// Custom collections with their card counts.
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]>

    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?>

    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]>

    /// Collection id → ids of the copies in it, for the binder covers (#172).
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]>

    /// Copy id → names of the custom collections it is in.
    func observeMemberships() -> AsyncStream<[Int64: [String]]>

    /// Creates a custom collection (`CollectionEntity.newCustom`); returns its row id.
    func createCollection(name: String, description: String?) async throws -> Int64

    /// Renames a collection and sets its cover (`CollectionEntity.updated`).
    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws

    /// Deletes a custom collection; its copies stay in All Cards. Throws for a collection that isn't custom.
    func deleteCollection(id: Int64) async throws

    func collection(uuid: String) async throws -> CollectionEntity?

    func observeCollection(uuid: String) -> AsyncStream<CollectionEntity?>

    // MARK: Catalog search (#99)

    /// Card search over the installed packs: the filter and order of `CardSearch.search` (SQL in Android's
    /// `CatalogDao.searchBy*`), with owned counts. `query` is the raw input for the set-name rule (#220).
    func observeSearch(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?) -> AsyncStream<SearchPage>

    /// `observeSearch` that ends with the error when the catalog can't be read, instead of finishing as if the search
    /// were done (review d5a): the screen shows `SearchResults.failed` rather than an empty result.
    func observeSearchThrowing(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?)
        -> AsyncThrowingStream<SearchPage, Error>

    // MARK: Wishlist (#134)

    /// Wanted prints, still wanted first (`WishlistRules.ordered`).
    func observeWishlist() -> AsyncStream<[WantedWithCard]>

    /// Entries the user has no copy of yet.
    func observeWishlistCount() -> AsyncStream<Int>

    func observeWanted(_ print: CardKey) -> AsyncStream<Bool>

    /// On the wishlist and not owned yet (`WishlistRules.isOpenWish`).
    func isOpenWish(_ print: CardKey) async throws -> Bool

    /// Puts a print on the wishlist; nothing changes when it is there already. No copy is made.
    func addToWishlist(_ print: CardKey) async throws

    func removeFromWishlist(_ print: CardKey) async throws

    // MARK: Backup (#13)

    /// Everything a backup holds (`BackupRepository.snapshot`), read in one transaction.
    func backupSnapshot() async throws -> BackupData

    /// What `BackupImportPlanner` needs to know about this device before an import.
    func importState(for data: BackupData) async throws -> BackupImportState

    /// Applies a plan in one transaction; a rejected row rolls everything back and throws `BackupFormatError`.
    func apply(_ plan: BackupImportPlan) async throws

    /// The whole merge of an already parsed backup: reads this device's state, plans and applies in one write
    /// transaction (Android `importInTransaction` in `db.withTransaction`), so an edit between reading and writing can't
    /// be overwritten by a plan made from older state (review d5a). Returns the applied plan.
    func importBackup(_ data: BackupData, collectionNamesByCopy: [String: [String]], now: Instant) async throws -> BackupImportPlan

    /// Whether the user owns no copy at all (the iOS counterpart of Android's restore-once check).
    func isCollectionEmpty() async throws -> Bool
}

extension CollectionStore {
    /// For stores whose search can't fail (test doubles): `observeSearch`, finishing when it does.
    public func observeSearchThrowing(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?)
        -> AsyncThrowingStream<SearchPage, Error>
    {
        let pages = observeSearch(terms, languages: languages, limit: limit, query: query)
        return AsyncThrowingStream { continuation in
            let task = Task {
                for await page in pages { continuation.yield(page) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// For stores without one write transaction to offer (test doubles): `importState`, plan, `apply`.
    public func importBackup(_ data: BackupData, collectionNamesByCopy: [String: [String]], now: Instant) async throws -> BackupImportPlan {
        let state = try await importState(for: data)
        let plan = BackupImportPlanner.plan(data, collectionNamesByCopy: collectionNamesByCopy, state: state, now: now)
        try await apply(plan)
        return plan
    }
}
