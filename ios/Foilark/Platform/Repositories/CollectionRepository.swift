// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// One card: its print in the requested language (or any), all its prints, and the user's copies of it. Android
/// `CardDetail` in `data/collections/CollectionRepository.kt`.
struct CardDetail: Sendable, Hashable {
    var card: CardEntity
    var set: CardSetEntity?
    var prints: [CardEntity]
    var copies: [CopyWithCard]
}

/// Collections over the database (ADR 0006): All Cards, automatic set collections, custom collections, the copies in
/// them, and the wishlist (#134). Port of android `data/collections/CollectionRepository.kt`.
///
/// The `CollectionStore` half (every Room query and write of the Kotlin class) is `GRDBCollectionStore`, which this
/// type hands every call to; it adds the calls Android has beyond that contract: the card detail, membership edits of
/// single copies, and the copy sheet's chips. It is the app's `collections` service, so `AppContainer.searchSource`
/// finds the `CollectionStore` here.
final class CollectionRepository: CollectionsService, CollectionStore, Sendable {
    let store: GRDBCollectionStore
    private let database: AppDatabase
    private let clock: @Sendable () -> Instant

    init(database: AppDatabase, images: (any ImageCache)? = nil, clock: @escaping @Sendable () -> Instant = { Instant.now() }) {
        self.database = database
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
            guard let card = CollectionRules.cardDetailPrint(language: language, prints: prints, copies: copies) else { return nil }
            return CardDetail(card: card, set: try catalog.set(card.setId), prints: prints, copies: copies)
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
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { store.observeWishlist() }
    func observeWishlistCount() -> AsyncStream<Int> { store.observeWishlistCount() }
    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> { store.observeWanted(print) }
    func isOpenWish(_ print: CardKey) async throws -> Bool { try await store.isOpenWish(print) }
    func addToWishlist(_ print: CardKey) async throws { try await store.addToWishlist(print) }
    func removeFromWishlist(_ print: CardKey) async throws { try await store.removeFromWishlist(print) }
    func backupSnapshot() async throws -> BackupData { try await store.backupSnapshot() }
    func importState(for data: BackupData) async throws -> BackupImportState { try await store.importState(for: data) }
    func apply(_ plan: BackupImportPlan) async throws { try await store.apply(plan) }
    func isCollectionEmpty() async throws -> Bool { try await store.isCollectionEmpty() }
}
