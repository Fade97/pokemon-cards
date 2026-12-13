// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// Collections over the database (ADR 0006): All Cards, automatic set collections, custom collections, the copies in
/// them, and the wishlist (#134). Port of android `data/collections/CollectionRepository.kt`.
///
/// The `CollectionStore` half (every Room query and write of the Kotlin class) is `GRDBCollectionStore`, which this
/// type hands every call to; it adds the calls Android has beyond that contract: the card detail, membership edits of
/// single copies, and the copy sheet's chips. It is also the card detail's `CardDetailStore`. It is the app's
/// `collections` service, so `AppContainer.searchSource` finds the `CollectionStore` here.
final class CollectionRepository: CollectionsService, CollectionStore, CardDetailStore, Sendable {
    let store: GRDBCollectionStore
    /// The review queue the Review screen finds through this service (see the `ReviewRepository` extension).
    let review: ReviewQueueRepository?
    private let database: AppDatabase
    private let clock: @Sendable () -> Instant

    init(
        database: AppDatabase, images: (any ImageCache)? = nil, review: ReviewQueueRepository? = nil,
        clock: @escaping @Sendable () -> Instant = { Instant.now() }
    ) {
        self.database = database
        self.review = review
        self.clock = clock
        store = GRDBCollectionStore(database: database, images: images, clock: clock)
    }

    // MARK: Beyond the contract

    /// The card detail (`observeCardDetail`): the print in `language` from the catalog, else from a copy, else any
    /// catalog print, else any copy's card (`CollectionRules.cardDetailPrint`); nil when neither knows the card.
    func observeCardDetail(cardId: String, language: String) -> AsyncStream<CardDetail?> {
        database.observe { db in
            let catalog = CatalogDao(db)
            let prints = try catalog.cardPrints(cardId)
            let copies = try CopyDao(db).copiesOfCard(cardId)
            let sets = try Dictionary(
                Set(prints.map(\.setId) + copies.map(\.card.setId)).compactMap { try catalog.set($0) }.map { ($0.id, $0) },
                uniquingKeysWith: { a, _ in a })
            return CardDetail.resolve(language: language, prints: prints, copies: copies) { sets[$0] }
        }
    }

    /// The custom collections a copy is in, for the copy sheet's chips.
    func observeCollectionIdsOf(copyId: Int64) -> AsyncStream<Set<Int64>> { store.observeCollectionIdsOf(copyId: copyId) }

    /// Puts copies into a custom collection; copies already in it stay once. A collection that is gone or not custom
    /// changes nothing. Bumps the collection's `updatedAt` like every write to a user row.
    func addCopies(_ copyIds: Set<Int64>, toCollection collectionId: Int64) async throws {
        let now = clock()
        try await database.write { db in
            let dao = CollectionDao(db)
            guard let collection = try dao.byId(collectionId), collection.kind == .custom else { return }
            for copyId in copyIds.sorted() {
                try dao.addCopy(CollectionCopyCrossRef(collectionId: collectionId, copyId: copyId))
            }
            try Self.touch(collection, now: now, in: db)
        }
    }

    /// Takes copies out of a custom collection; they stay in All Cards.
    func removeCopies(_ copyIds: Set<Int64>, fromCollection collectionId: Int64) async throws {
        let now = clock()
        try await database.write { db in
            let dao = CollectionDao(db)
            guard let collection = try dao.byId(collectionId) else { return }
            for copyId in copyIds.sorted() {
                try dao.removeCopy(CollectionCopyCrossRef(collectionId: collectionId, copyId: copyId))
            }
            try Self.touch(collection, now: now, in: db)
        }
    }

    /// Moves copies from one custom collection to another in one transaction: out of `from`, into `to`. A target that
    /// is gone or not custom changes nothing, so a copy never drops out of both.
    func moveCopies(_ copyIds: Set<Int64>, from: Int64, to: Int64) async throws {
        guard from != to else { return }
        let now = clock()
        try await database.write { db in
            let dao = CollectionDao(db)
            guard let target = try dao.byId(to), target.kind == .custom else { return }
            for copyId in copyIds.sorted() {
                try dao.removeCopy(CollectionCopyCrossRef(collectionId: from, copyId: copyId))
                try dao.addCopy(CollectionCopyCrossRef(collectionId: to, copyId: copyId))
            }
            if let source = try dao.byId(from) { try Self.touch(source, now: now, in: db) }
            try Self.touch(target, now: now, in: db)
        }
    }

    /// Every copy now (Kotlin `observeAllCopies().first()`), for one-shot reads such as the milestones seed.
    func allCopies() async throws -> [CopyWithCard] { try await database.read { try CopyDao($0).allCopies() } }

    /// The copies in one set now (Kotlin `observeCopiesInSet(setId).first()`).
    func copiesInSet(_ setId: String) async throws -> [CopyWithCard] {
        try await database.read { try CopyDao($0).copiesInSet(setId) }
    }

    private static func touch(_ collection: CollectionEntity, now: Instant, in db: Database) throws {
        var updated = collection
        updated.updatedAt = now
        try CollectionDao(db).update(updated)
    }

    // MARK: CollectionStore (forwarded)

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> { store.observeAllCopies() }
    func observeOwnedLanguages() -> AsyncStream<[String]> { store.observeOwnedLanguages() }
    func observeSetCompletion(languages: Set<String>?) -> AsyncStream<[SetCompletion]> { store.observeSetCompletion(languages: languages) }
    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?> {
        store.observeSetDetail(setId: setId, languages: languages)
    }
    func observeCopiesOfCard(cardId: String) -> AsyncStream<[CopyWithCard]> { store.observeCopiesOfCard(cardId: cardId) }
    func observePrints(cardId: String) -> AsyncStream<[CardEntity]> { store.observePrints(cardId: cardId) }
    @discardableResult
    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64 {
        try await store.saveCopy(copy, collectionIds: collectionIds)
    }
    func deleteCopy(id: Int64) async throws { try await store.deleteCopy(id: id) }
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { store.observeCustomCollections() }
    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?> { store.observeCollection(id: id) }
    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]> { store.observeCopiesInCollection(id: id) }
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { store.observeCollectionCopyIds() }
    func observeMemberships() -> AsyncStream<[Int64: [String]]> { store.observeMemberships() }
    @discardableResult
    func createCollection(name: String, description: String?) async throws -> Int64 {
        try await store.createCollection(name: name, description: description)
    }
    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws {
        try await store.updateCollection(id: id, name: name, description: description, coverCopyUuid: coverCopyUuid)
    }
    func deleteCollection(id: Int64) async throws { try await store.deleteCollection(id: id) }
    func collection(uuid: String) async throws -> CollectionEntity? { try await store.collection(uuid: uuid) }
    func observeCollection(uuid: String) -> AsyncStream<CollectionEntity?> { store.observeCollection(uuid: uuid) }
    func observeSearch(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?) -> AsyncStream<SearchPage> {
        store.observeSearch(terms, languages: languages, limit: limit, query: query)
    }

    func observeSearchThrowing(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?)
        -> AsyncThrowingStream<SearchPage, Error>
    {
        store.observeSearchThrowing(terms, languages: languages, limit: limit, query: query)
    }
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { store.observeWishlist() }
    func observeWishlistCount() -> AsyncStream<Int> { store.observeWishlistCount() }
    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> { store.observeWanted(print) }
    func isOpenWish(_ print: CardKey) async throws -> Bool { try await store.isOpenWish(print) }
    func addToWishlist(_ print: CardKey) async throws { try await store.addToWishlist(print) }
    func removeFromWishlist(_ print: CardKey) async throws { try await store.removeFromWishlist(print) }
    func backupSnapshot() async throws -> BackupData { try await store.backupSnapshot() }
    func importState(for data: BackupData) async throws -> BackupImportState { try await store.importState(for: data) }
    func apply(_ plan: BackupImportPlan) async throws { try await store.apply(plan) }
    func importBackup(_ data: BackupData, collectionNamesByCopy: [String: [String]], now: Instant) async throws -> BackupImportPlan {
        try await store.importBackup(data, collectionNamesByCopy: collectionNamesByCopy, now: now)
    }
    func isCollectionEmpty() async throws -> Bool { try await store.isCollectionEmpty() }
}

/// The Review screen looks for its `ReviewRepository` among the container's service slots
/// (`AppContainer.resolvedReviewRepository`); the review queue adds copies to the collection, so the collections service
/// carries it and hands every call to `review`. Without one (a store built for tests) the queue is empty.
extension CollectionRepository: ReviewRepository {
    func observeItems() -> AsyncStream<[ReviewItem]> { review?.observeItems() ?? Self.single([]) }
    func observeCount() -> AsyncStream<Int> { review?.observeCount() ?? Self.single(0) }
    func observeScanTarget() -> AsyncStream<CollectionEntity?> { review?.observeScanTarget() ?? Self.single(nil) }
    func scanTargetUuid() async -> String? { await review?.scanTargetUuid() }

    func confirm(
        itemId: Int64, rank: Int, finish: Finish, edition: Edition, condition: Condition, quantity: Int, targetUuid: String?
    ) async throws -> ConfirmedReview {
        guard let review else { throw ReviewQueueError.itemGone(itemId) }
        return try await review.confirm(
            itemId: itemId, rank: rank, finish: finish, edition: edition, condition: condition, quantity: quantity,
            targetUuid: targetUuid
        )
    }

    func undoConfirm(_ confirmed: ConfirmedReview) async throws -> Bool { try await review?.undoConfirm(confirmed) ?? false }

    func pickCard(itemId: Int64, cardId: String, language: String) async throws -> PickedCandidate? {
        try await review?.pickCard(itemId: itemId, cardId: cardId, language: language)
    }

    func saveDraft(
        itemId: Int64, rank: Int?, finish: Finish?, edition: Edition?, condition: Condition?, quantity: Int?
    ) async throws -> Bool {
        try await review?.saveDraft(
            itemId: itemId, rank: rank, finish: finish, edition: edition, condition: condition, quantity: quantity
        ) ?? false
    }

    func skip(itemId: Int64) async throws -> Bool { try await review?.skip(itemId: itemId) ?? false }

    func discard(itemId: Int64) async throws -> Bool { try await review?.discard(itemId: itemId) ?? false }

    /// One value, then open until the consumer stops, as a Room flow.
    private static func single<T: Sendable>(_ value: T) -> AsyncStream<T> {
        AsyncStream { continuation in
            continuation.yield(value)
            continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        }
    }
}
