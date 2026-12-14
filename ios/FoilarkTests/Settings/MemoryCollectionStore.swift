// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// A `CollectionStore` in memory, for the backup tests: the backup methods work like the GRDB store will (a snapshot,
/// the state an import needs, a plan applied in one go), everything else answers with an empty stream. The import goes
/// through the real `BackupImportPlanner`, so what these tests show is what the planner and the service do together.
final class MemoryCollectionStore: CollectionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var sets: [String: CardSetEntity] = [:]
    private var cards: [CardKey: CardEntity] = [:]
    private var copies: [OwnedCopyEntity] = []
    private var collections: [CollectionEntity] = []
    private var memberships: [String: Set<String>] = [:]
    private var alerts: [PriceAlertEntity] = []
    private var wanted: [WantedCardEntity] = []
    private var nextCopyId: Int64 = 1
    private var nextCollectionId: Int64 = 1
    private var nextWantedId: Int64 = 1
    /// Makes `apply` fail, as a rejected row does (the store rolls back).
    var failsOnApply = false
    private var insideImport = false
    private var transactionalImportCount = 0
    private var piecewiseApplyCount = 0
    /// Imports that went through the one-transaction `importBackup` (review d5b).
    var transactionalImports: Int { lock.withLock { transactionalImportCount } }
    /// `apply` calls made outside `importBackup`: a caller that read the state and wrote the plan in two steps.
    var piecewiseApplies: Int { lock.withLock { piecewiseApplyCount } }

    init(
        sets: [CardSetEntity] = [], cards: [CardEntity] = [], copies: [OwnedCopyEntity] = [],
        collections: [CollectionEntity] = [], memberships: [String: Set<String>] = [:],
        alerts: [PriceAlertEntity] = [], wanted: [WantedCardEntity] = []
    ) {
        for set in sets { self.sets[set.id] = set }
        for card in cards { self.cards[card.key] = card }
        for copy in copies { insertCopy(copy) }
        for collection in collections { insertCollection(collection) }
        self.memberships = memberships
        self.alerts = alerts
        for entry in wanted { insertWanted(entry) }
    }

    // MARK: Inspection

    var allCopies: [OwnedCopyEntity] { lock.withLock { copies } }
    var allCollections: [CollectionEntity] { lock.withLock { collections } }
    var allMemberships: [String: Set<String>] { lock.withLock { memberships } }
    var allAlerts: [PriceAlertEntity] { lock.withLock { alerts } }
    var allWanted: [WantedCardEntity] { lock.withLock { wanted } }
    var allCards: [CardEntity] { lock.withLock { Array(cards.values) } }

    private func insertCopy(_ copy: OwnedCopyEntity) {
        var row = copy
        row.id = nextCopyId
        nextCopyId += 1
        copies.append(row)
    }

    private func insertCollection(_ collection: CollectionEntity) {
        var row = collection
        row.id = nextCollectionId
        nextCollectionId += 1
        collections.append(row)
    }

    private func insertWanted(_ entry: WantedCardEntity) {
        var row = entry
        row.id = nextWantedId
        nextWantedId += 1
        wanted.append(row)
    }

    // MARK: Backup

    func backupSnapshot() async throws -> BackupData {
        lock.withLock {
            BackupData(
                sets: sets.values.sorted { $0.id < $1.id },
                cards: cards.values.sorted { ($0.id, $0.language) < ($1.id, $1.language) },
                copies: copies,
                collections: collections.filter { $0.kind == .custom },
                memberships: memberships.mapValues { $0.sorted() },
                alerts: alerts,
                wanted: wanted
            )
        }
    }

    func importState(for data: BackupData) async throws -> BackupImportState {
        lock.withLock {
            let referenced = BackupImportState.referencedCopyUuids(data)
            let named = Set(data.collections.map(\.uuid))
            return BackupImportState(
                knownCards: Set(cards.keys),
                copies: Dictionary(
                    copies.filter { referenced.contains($0.uuid) }.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a }
                ),
                customCollections: collections.filter { $0.kind == .custom },
                collectionsByUuid: Dictionary(
                    collections.filter { named.contains($0.uuid) }.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a }
                ),
                alertUuids: Set(alerts.map(\.uuid)),
                wantedUuids: Set(wanted.map(\.uuid)),
                wantedPrints: Set(wanted.map(\.cardKey))
            )
        }
    }

    /// The whole import as one step, the way the GRDB store runs it in one write transaction.
    func importBackup(_ data: BackupData, collectionNamesByCopy: [String: [String]], now: Instant) async throws -> BackupImportPlan {
        lock.withLock {
            transactionalImportCount += 1
            insideImport = true
        }
        defer { lock.withLock { insideImport = false } }
        let state = try await importState(for: data)
        let plan = BackupImportPlanner.plan(data, collectionNamesByCopy: collectionNamesByCopy, state: state, now: now)
        try await apply(plan)
        return plan
    }

    func apply(_ plan: BackupImportPlan) async throws {
        try lock.withLock {
            if !insideImport { piecewiseApplyCount += 1 }
            if failsOnApply { throw BackupFormatError("Backup doesn't fit this app's data: constraint failed") }
            for set in plan.setsIfMissing where sets[set.id] == nil { sets[set.id] = set }
            for card in plan.cardsIfMissing where cards[card.key] == nil { cards[card.key] = card }
            for copy in plan.copyInserts { insertCopy(copy) }
            for update in plan.copyUpdates {
                if let index = copies.firstIndex(where: { $0.id == update.id }) { copies[index] = update }
            }
            for collection in plan.collectionInserts { insertCollection(collection) }
            for update in plan.collectionUpdates {
                if let index = collections.firstIndex(where: { $0.id == update.id }) { collections[index] = update }
            }
            for member in plan.memberships { memberships[member.collectionUuid, default: []].insert(member.copyUuid) }
            alerts.append(contentsOf: plan.alertInserts)
            for entry in plan.wantedInserts { insertWanted(entry) }
        }
    }

    func isCollectionEmpty() async throws -> Bool { lock.withLock { copies.isEmpty } }

    // MARK: Reading the collection

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> {
        let rows = lock.withLock {
            copies.compactMap { copy -> CopyWithCard? in
                guard let card = cards[copy.cardKey], let set = sets[card.setId] else { return nil }
                return CopyWithCard(copy: copy, card: card, set: set)
            }
        }
        return AsyncStream { continuation in
            continuation.yield(rows)
            continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        }
    }

    func observePrints(cardId: String) -> AsyncStream<[CardEntity]> {
        let prints = lock.withLock { cards.values.filter { $0.id == cardId }.sorted { $0.language < $1.language } }
        return AsyncStream { continuation in
            continuation.yield(prints)
            continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        }
    }

    // MARK: Not needed here

    private func nothing<T>(_ type: T.Type = T.self) -> AsyncStream<T> { AsyncStream { $0.finish() } }

    func observeOwnedLanguages() -> AsyncStream<[String]> { nothing() }
    func observeSetCompletion(languages: Set<String>?) -> AsyncStream<[SetCompletion]> { nothing() }
    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?> { nothing() }
    func observeCopiesOfCard(cardId: String) -> AsyncStream<[CopyWithCard]> { nothing() }
    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64 { copy.id }
    func deleteCopy(id: Int64) async throws {}
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { nothing() }
    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?> { nothing() }
    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]> { nothing() }
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { nothing() }
    func observeMemberships() -> AsyncStream<[Int64: [String]]> { nothing() }
    func createCollection(name: String, description: String?) async throws -> Int64 { 0 }
    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws {}
    func deleteCollection(id: Int64) async throws {}
    func collection(uuid: String) async throws -> CollectionEntity? { nil }
    func observeCollection(uuid: String) -> AsyncStream<CollectionEntity?> { nothing() }
    func observeSearch(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?) -> AsyncStream<SearchPage> { nothing() }

    /// Makes the throwing search end with this error (a catalog that can't be read).
    var searchError: (any Error)?

    func observeSearchThrowing(_ terms: SearchTerms, languages: Set<String>, limit: Int, query: String?)
        -> AsyncThrowingStream<SearchPage, Error>
    {
        let error = searchError
        return AsyncThrowingStream { continuation in
            if let error { continuation.finish(throwing: error) }
        }
    }
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { nothing() }
    func observeWishlistCount() -> AsyncStream<Int> { nothing() }
    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> { nothing() }
    func isOpenWish(_ print: CardKey) async throws -> Bool { false }
    func addToWishlist(_ print: CardKey) async throws {}
    func removeFromWishlist(_ print: CardKey) async throws {}
}
