// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
@testable import FoilarkCore

/// An in-memory stand-in for the Room database of android `BackupTest`: the same queries the backup needs (snapshot
/// orders, insert-if-missing, uuid lookups) and an `apply` of `BackupImportPlan` like the GRDB store will do.
final class FxMemoryDatabase {
    var sets: [CardSetEntity] = []
    var cards: [CardEntity] = []
    var copies: [OwnedCopyEntity] = []
    var collections: [CollectionEntity] = []
    var members: [CollectionCopyCrossRef] = []
    var alerts: [PriceAlertEntity] = []
    var wanted: [WantedCardEntity] = []
    private var nextId: Int64 = 1
    var clock: Instant
    /// How often an import asked for the alert check to be scheduled.
    var alertSchedules = 0

    init(clock: Instant = fxClockStart) { self.clock = clock }

    func advance(_ seconds: Int64) { clock = clock.plus(seconds: seconds) }

    private func newId() -> Int64 {
        defer { nextId += 1 }
        return nextId
    }

    func seedCatalog() {
        insertSetsIfMissing(fxCatalogSets)
        insertCardsIfMissing(fxCatalogCards)
    }

    func insertSetsIfMissing(_ new: [CardSetEntity]) {
        for set in new where !sets.contains(where: { $0.id == set.id }) { sets.append(set) }
    }

    func insertCardsIfMissing(_ new: [CardEntity]) {
        for card in new where !hasCard(card.key) { cards.append(card) }
    }

    func hasCard(_ key: CardKey) -> Bool { cards.contains { $0.key == key } }

    // MARK: CollectionRepository

    @discardableResult
    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) -> Int64 {
        var saved = copy.forSave(now: clock)
        if saved.id == 0 {
            saved.id = newId()
            copies.append(saved)
        } else {
            copies = copies.map { $0.id == saved.id ? saved : $0 }
        }
        members.removeAll { $0.copyId == saved.id }
        for id in collectionIds.sorted() { members.append(CollectionCopyCrossRef(collectionId: id, copyId: saved.id)) }
        return saved.id
    }

    func createCollection(_ name: String, _ description: String?) -> Int64 {
        var collection = CollectionEntity.newCustom(name: name, description: description, now: clock)
        collection.id = newId()
        collections.append(collection)
        return collection.id
    }

    func updateCollection(id: Int64, name: String, description: String?, cover: String?) {
        collections = collections.map { $0.id == id ? $0.updated(name: name, description: description, coverCopyUuid: cover, now: clock) : $0 }
    }

    func addToWishlist(_ print: CardKey) {
        guard WishlistRules.shouldInsert(print, into: wanted) else { return }
        wanted.append(WantedCardEntity(id: newId(), cardId: print.id, cardLanguage: print.language, createdAt: clock))
    }

    func copy(uuid: String) -> OwnedCopyEntity? { copies.first { $0.uuid == uuid } }

    var customCollections: [CollectionEntity] { collections.filter { $0.kind == .custom }.sorted { $0.name < $1.name } }

    func collectionIds(ofCopy id: Int64) -> Set<Int64> { Set(members.filter { $0.copyId == id }.map(\.collectionId)) }

    func cardCount(_ collection: CollectionEntity) -> Int {
        members.filter { $0.collectionId == collection.id }.compactMap { m in copies.first { $0.id == m.copyId }?.quantity }.reduce(0, +)
    }

    /// `WishlistDao.observeWishlist`.
    var wishlist: [WantedWithCard] {
        WishlistRules.ordered(wanted.map { w in
            let card = cards.first { $0.key == w.cardKey }!
            let owned = copies.filter { $0.cardKey == w.cardKey }.reduce(0) { $0 + $1.quantity }
            return WantedWithCard(wanted: w, card: card, set: sets.first { $0.id == card.setId }!, owned: owned)
        })
    }

    var wishlistCount: Int { WishlistRules.openCount(wanted, ownedPrints: Set(copies.map(\.cardKey))) }

    /// `copiesOf` in the Kotlin test: every field but the row id, sorted by uuid.
    var copiesForComparison: [OwnedCopyEntity] {
        copies.map { c -> OwnedCopyEntity in
            var c = c
            c.id = 0
            return c
        }.sorted { $0.uuid < $1.uuid }
    }

    // MARK: BackupRepository

    func snapshot() -> BackupData {
        let needed = Set(copies.map(\.cardKey)).union(alerts.map { CardKey(id: $0.cardId, language: $0.cardLanguage) }).union(wanted.map(\.cardKey))
        let backupCards = cards.filter { needed.contains($0.key) }.sorted {
            ($0.setId, $0.localId, $0.language) < ($1.setId, $1.localId, $1.language)
        }
        let setIds = Set(backupCards.map(\.setId))
        let custom = customCollections
        var memberships: [String: [String]] = [:]
        for m in members {
            guard let c = collections.first(where: { $0.id == m.collectionId }), c.kind == .custom,
                  let copy = copies.first(where: { $0.id == m.copyId }) else { continue }
            memberships[c.uuid, default: []].append(copy.uuid)
        }
        return BackupData(
            sets: sets.filter { setIds.contains($0.id) }.sorted { $0.id < $1.id },
            cards: backupCards,
            copies: copies.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) },
            collections: custom,
            memberships: memberships,
            alerts: alerts.sorted { $0.createdAt < $1.createdAt },
            wanted: wanted.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        )
    }

    func export(_ type: BackupFileType) -> String { BackupFile.export(snapshot(), type: type, exportedAt: clock) }

    func importState(_ data: BackupData, names: [String: [String]]) -> BackupImportState {
        let uuids = BackupImportState.referencedCopyUuids(data, collectionNamesByCopy: names)
        return BackupImportState(
            knownCards: Set(cards.map(\.key)),
            copies: Dictionary(uniqueKeysWithValues: copies.filter { uuids.contains($0.uuid) }.map { ($0.uuid, $0) }),
            customCollections: customCollections,
            collectionsByUuid: Dictionary(uniqueKeysWithValues: collections.map { ($0.uuid, $0) }),
            alertUuids: Set(alerts.map(\.uuid)),
            wantedUuids: Set(wanted.map(\.uuid)),
            wantedPrints: Set(wanted.map(\.cardKey))
        )
    }

    func apply(_ plan: BackupImportPlan) {
        insertSetsIfMissing(plan.setsIfMissing)
        insertCardsIfMissing(plan.cardsIfMissing)
        for var copy in plan.copyInserts {
            copy.id = newId()
            copies.append(copy)
        }
        for copy in plan.copyUpdates { copies = copies.map { $0.id == copy.id ? copy : $0 } }
        for var collection in plan.collectionInserts {
            collection.id = newId()
            collections.append(collection)
        }
        for collection in plan.collectionUpdates { collections = collections.map { $0.id == collection.id ? collection : $0 } }
        for m in plan.memberships {
            guard let c = collections.first(where: { $0.uuid == m.collectionUuid }), let copy = copy(uuid: m.copyUuid) else { continue }
            let ref = CollectionCopyCrossRef(collectionId: c.id, copyId: copy.id)
            if !members.contains(ref) { members.append(ref) }
        }
        alerts += plan.alertInserts
        for var w in plan.wantedInserts {
            w.id = newId()
            wanted.append(w)
        }
    }

    /// `BackupRepository.import(InputStream)`.
    @discardableResult
    func importText(_ text: String) throws -> ImportResult {
        let parsed = try BackupFile.parse(text, now: clock)
        let plan = BackupImportPlanner.plan(parsed.data, collectionNamesByCopy: parsed.collectionNamesByCopy,
                                            state: importState(parsed.data, names: parsed.collectionNamesByCopy), now: clock)
        apply(plan)
        if plan.schedulesAlertCheck { alertSchedules += 1 }
        return plan.result
    }
}
