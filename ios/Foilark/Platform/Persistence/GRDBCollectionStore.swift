// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB

/// `CollectionStore` on GRDB: port of android `CollectionRepository`, `BackupRepository` (storage half), the
/// `RoomCatalogSource` reads and `CardSearch`. Rules come from FoilarkCore (`OwnedCopyEntity.forSave`,
/// `CollectionEntity.newCustom/updated`, `buildSetSlots`, `BackupImportPlanner`); this type only reads and writes.
final class GRDBCollectionStore: CollectionStore {
    private let database: AppDatabase
    /// The copies' own photos, deleted with their copy.
    private let images: (any ImageCache)?
    private let clock: @Sendable () -> Instant

    init(database: AppDatabase, images: (any ImageCache)? = nil, clock: @escaping @Sendable () -> Instant = { Instant.now() }) {
        self.database = database
        self.images = images
        self.clock = clock
    }

    // MARK: Copies

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> { database.observeAllCopies() }

    func observeOwnedLanguages() -> AsyncStream<[String]> { database.observeOwnedLanguages() }

    /// Set collections in `languages`; nil means every language the user owns (Kotlin `flatMapLatest` over the owned
    /// languages, here one snapshot).
    func observeSetCompletion(languages: Set<String>?) -> AsyncStream<[SetCompletion]> {
        database.observe { db in
            let dao = CopyDao(db)
            let langs = try languages.map { Array($0).sorted() } ?? dao.ownedLanguages()
            return langs.isEmpty ? [] : try dao.setCompletion(langs)
        }
    }

    /// Nil while the set is unknown (a stale link).
    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?> {
        database.observe { db in
            let catalog = CatalogDao(db)
            guard let set = try catalog.set(setId) else { return nil }
            let cards = try catalog.cardsInSet(setId)
            let copies = try CopyDao(db).copiesInSet(setId)
            return SetDetail(set: set, catalogCards: cards, copies: copies, languages: languages)
        }
    }

    func observeCopiesOfCard(cardId: String) -> AsyncStream<[CopyWithCard]> { database.observeCopiesOfCard(cardId) }

    func observePrints(cardId: String) -> AsyncStream<[CardEntity]> { database.observeCardPrints(cardId) }

    /// Adds a copy (id 0) or saves an edited one, and puts it into exactly `collectionIds`.
    @discardableResult
    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64 {
        let now = clock()
        return try await database.write { db in
            let copies = CopyDao(db)
            let collections = CollectionDao(db)
            let saved = copy.forSave(now: now)
            let id: Int64
            if saved.id == 0 {
                id = try copies.insert(saved)
            } else {
                try copies.update(saved)
                id = saved.id
            }
            try collections.removeCopyFromAll(id)
            // The sheet's choice against the database as it is now (review d5b): a collection deleted while the sheet
            // was open is left out instead of failing the whole save on its foreign key.
            for collectionId in collectionIds.sorted() where try collections.byId(collectionId) != nil {
                try collections.addCopy(CollectionCopyCrossRef(collectionId: collectionId, copyId: id))
            }
            return id
        }
    }

    func deleteCopy(id: Int64) async throws {
        let deleted: OwnedCopyEntity? = try await database.write { db in
            let copies = CopyDao(db)
            guard let copy = try copies.byId(id) else { return nil }
            try copies.delete(copy)
            return copy
        }
        if let deleted, let images { try await images.deleteScan(copyUuid: deleted.uuid) }
    }

    // MARK: Custom collections

    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { database.observeCustomCollections() }

    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?> { database.observeCollection(id: id) }

    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]> { database.observeCopiesInCollection(id) }

    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> {
        database.observe { db in
            var out: [Int64: Set<Int64>] = [:]
            for ref in try CollectionDao(db).allMemberships() { out[ref.collectionId, default: []].insert(ref.copyId) }
            return out
        }
    }

    /// The custom collections a copy is in (Kotlin `observeCollectionIdsOf`), for the copy sheet's chips.
    func observeCollectionIdsOf(copyId: Int64) -> AsyncStream<Set<Int64>> {
        database.observe { Set(try CollectionDao($0).collectionIdsOf(copyId)) }
    }

    func observeMemberships() -> AsyncStream<[Int64: [String]]> {
        database.observe { db in
            var out: [Int64: [String]] = [:]
            for row in try CollectionDao(db).memberships() { out[row.copyId, default: []].append(row.name) }
            return out
        }
    }

    func createCollection(name: String, description: String?) async throws -> Int64 {
        let collection = CollectionEntity.newCustom(name: name, description: description, now: clock())
        return try await database.write { try CollectionDao($0).insert(collection) }
    }

    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws {
        let now = clock()
        try await database.write { db in
            let dao = CollectionDao(db)
            guard let current = try dao.byId(id) else { return }
            try dao.update(current.updated(name: name, description: description, coverCopyUuid: coverCopyUuid, now: now))
        }
    }

    func deleteCollection(id: Int64) async throws {
        try await database.write { db in
            let dao = CollectionDao(db)
            guard let current = try dao.byId(id) else { return }
            guard current.isDeletable else { throw CollectionStoreError.notCustom }
            try dao.delete(current)
        }
    }

    func collection(uuid: String) async throws -> CollectionEntity? {
        try await database.read { try CollectionDao($0).byUuid(uuid) }
    }

    func observeCollection(uuid: String) -> AsyncStream<CollectionEntity?> { database.observeCollection(uuid: uuid) }

    // MARK: Catalog search

    func observeSearch(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?) -> AsyncStream<SearchPage> {
        database.observeSearch(terms, languages: languages.sorted(), limit: limit, query: query)
    }

    func observeSearchThrowing(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?)
        -> AsyncThrowingStream<SearchPage, Error>
    {
        database.observeSearchThrowing(terms, languages: languages.sorted(), limit: limit, query: query)
    }

    // MARK: Wishlist

    func observeWishlist() -> AsyncStream<[WantedWithCard]> { database.observeWishlist() }

    func observeWishlistCount() -> AsyncStream<Int> { database.observeWishlistOpenCount() }

    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> {
        database.observeIsWanted(cardId: print.id, language: print.language)
    }

    func isOpenWish(_ print: CardKey) async throws -> Bool {
        try await database.read { try WishlistDao($0).isOpenWish(cardId: print.id, language: print.language) }
    }

    func addToWishlist(_ print: CardKey) async throws {
        let wanted = WantedCardEntity(cardId: print.id, cardLanguage: print.language, createdAt: clock())
        try await database.write { try WishlistDao($0).insert(wanted) }
    }

    func removeFromWishlist(_ print: CardKey) async throws {
        try await database.write { try WishlistDao($0).delete(cardId: print.id, language: print.language) }
    }

    // MARK: Backup

    func backupSnapshot() async throws -> BackupData {
        try await database.read { db in
            let catalog = CatalogDao(db)
            var memberships: [String: [String]] = [:]
            for row in try CollectionDao(db).membershipUuids() {
                memberships[row.collectionUuid, default: []].append(row.copyUuid)
            }
            return BackupData(
                sets: try catalog.backupSets(),
                cards: try catalog.backupCards(),
                copies: try CopyDao(db).all(),
                collections: try CollectionDao(db).allCustom(),
                memberships: memberships,
                alerts: try PriceAlertDao(db).all(),
                wanted: try WishlistDao(db).all()
            )
        }
    }

    func importState(for data: BackupData) async throws -> BackupImportState {
        try await database.read { db in try Self.importState(for: data, in: db) }
    }

    /// Reads the state, plans and applies in one write transaction (review d5a, Android `db.withTransaction`).
    func importBackup(_ data: BackupData, collectionNamesByCopy: [String: [String]], now: Instant) async throws -> BackupImportPlan {
        do {
            return try await database.write { db in
                let state = try Self.importState(for: data, in: db)
                let plan = BackupImportPlanner.plan(data, collectionNamesByCopy: collectionNamesByCopy, state: state, now: now)
                try Self.apply(plan, in: db)
                return plan
            }
        } catch let error as DatabaseError {
            throw BackupFormatError("Backup doesn't fit this app's data: \(error.message ?? error.description)")
        } catch let error as StoredValueError {
            throw BackupFormatError("Backup doesn't fit this app's data: \(error)")
        }
    }

    static func importState(for data: BackupData, in db: Database) throws -> BackupImportState {
        do {
            let catalog = CatalogDao(db)
            let copies = CopyDao(db)
            let collections = CollectionDao(db)
            // Cards the rows of the file point to, as `catalog.hasCard` sees them before the import.
            var referenced = Set(data.copies.map(\.cardKey))
            referenced.formUnion(data.alerts.map { CardKey(id: $0.cardId, language: $0.cardLanguage) })
            referenced.formUnion(data.wanted.map(\.cardKey))
            let known = try referenced.filter { try catalog.hasCard($0.id, language: $0.language) }

            var localCopies: [String: OwnedCopyEntity] = [:]
            for uuid in BackupImportState.referencedCopyUuids(data) {
                if let copy = try copies.byUuid(uuid) { localCopies[uuid] = copy }
            }
            let custom = try collections.allCustom()
            var byUuid = Dictionary(custom.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
            for collection in data.collections where byUuid[collection.uuid] == nil {
                if let local = try collections.byUuid(collection.uuid) { byUuid[collection.uuid] = local }
            }
            let alerts = PriceAlertDao(db)
            let alertUuids = try Set(data.alerts.map(\.uuid).filter { try alerts.byUuid($0) != nil })
            let wanted = try WishlistDao(db).all()
            return BackupImportState(
                knownCards: Set(known),
                copies: localCopies,
                customCollections: custom,
                collectionsByUuid: byUuid,
                alertUuids: alertUuids,
                wantedUuids: Set(wanted.map(\.uuid)),
                wantedPrints: Set(wanted.map(\.cardKey))
            )
        }
    }

    /// One transaction; a rejected row rolls everything back (#127) and throws `BackupFormatError`.
    func apply(_ plan: BackupImportPlan) async throws {
        do {
            try await database.write { db in try Self.apply(plan, in: db) }
        } catch let error as DatabaseError {
            throw BackupFormatError("Backup doesn't fit this app's data: \(error.message ?? error.description)")
        } catch let error as StoredValueError {
            throw BackupFormatError("Backup doesn't fit this app's data: \(error)")
        }
    }

    static func apply(_ plan: BackupImportPlan, in db: Database) throws {
        let catalog = CatalogDao(db)
        let copies = CopyDao(db)
        let collections = CollectionDao(db)
        // Catalog rows only fill gaps: a language pack's data wins over a backup's copy of it.
        try catalog.insertSetsIfMissing(plan.setsIfMissing)
        try catalog.insertCardsIfMissing(plan.cardsIfMissing)
        for copy in plan.copyInserts { try copies.insert(copy) }
        for copy in plan.copyUpdates { try copies.update(copy) }
        for collection in plan.collectionInserts { try collections.insert(collection) }
        for collection in plan.collectionUpdates { try collections.update(collection) }
        for membership in plan.memberships {
            guard let collection = try collections.byUuid(membership.collectionUuid),
                  let copy = try copies.byUuid(membership.copyUuid) else { continue }
            try collections.addCopy(CollectionCopyCrossRef(collectionId: collection.id, copyId: copy.id))
        }
        let alerts = PriceAlertDao(db)
        for alert in plan.alertInserts { try alerts.upsert(alert) }
        let wishlist = WishlistDao(db)
        for wanted in plan.wantedInserts { try wishlist.insert(wanted) }
    }

    func isCollectionEmpty() async throws -> Bool {
        try await database.read { try !(Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM owned_copies)") ?? false) }
    }
}

enum CollectionStoreError: Error, CustomStringConvertible {
    /// Kotlin `require(current.kind == CUSTOM)`.
    case notCustom

    var description: String { "Only custom collections can be deleted" }
}

/// `PriceAlertStore` on the database: android `RoomPriceAlertStore`.
final class GRDBPriceAlertStore: PriceAlertStore {
    private let database: AppDatabase

    init(database: AppDatabase) { self.database = database }

    func observeAll() -> AsyncStream<[PriceAlert]> {
        database.observe { try PriceAlertDao($0).all().map(PriceAlert.init) }
    }

    func all() async throws -> [PriceAlert] {
        try await database.read { try PriceAlertDao($0).all().map(PriceAlert.init) }
    }

    func count() async throws -> Int {
        try await database.read { try PriceAlertDao($0).count() }
    }

    func save(_ alert: PriceAlert) async throws {
        let entity = alert.entity
        try await database.write { try PriceAlertDao($0).upsert(entity) }
    }

    func update(_ alerts: [PriceAlert]) async throws {
        let entities = alerts.map(\.entity)
        try await database.write { try PriceAlertDao($0).update(entities) }
    }

    func delete(uuid: String) async throws {
        try await database.write { try PriceAlertDao($0).delete(uuid) }
    }
}
