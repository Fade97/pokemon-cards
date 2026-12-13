// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/*
 * The import rules of android `data/backup/BackupRepository.kt`, without Room. Kotlin decides and writes inside one
 * transaction; here `BackupImportPlanner` decides from a `BackupImportState` the store read, and the store applies the
 * resulting `BackupImportPlan` in one transaction (`CollectionStore.apply`). Same results, same `ImportResult`.
 *
 * Rows are matched by uuid, never by the local row id, so an import is idempotent and can merge a backup into a
 * collection that changed since. A copy or collection in the file replaces the local one when the file's `updatedAt`
 * is not older and the content differs; otherwise the local one stays. Memberships are merged as a union.
 * Wishlist entries and price alerts are added by new uuid only; an alert that exists keeps its local state.
 */

/// What an import changed. Importing the same file again adds and updates nothing.
public struct ImportResult: Sendable, Hashable {
    public var copiesAdded = 0
    public var copiesUpdated = 0
    public var copiesUnchanged = 0
    /// Copies of cards neither the backup nor this phone's catalog has; left out instead of failing the import.
    public var copiesSkipped = 0
    public var collectionsAdded = 0
    public var collectionsUpdated = 0
    public var alertsAdded = 0
    /// Alerts this phone already has (same uuid); they keep their local state.
    public var alertsUnchanged = 0
    /// Alerts on cards neither the backup nor this phone's catalog has.
    public var alertsSkipped = 0
    /// Wishlist entries (#134) added; a print that is already on the wishlist is left as it is.
    public var wantedAdded = 0
    /// Wishlist entries on cards neither the backup nor this phone's catalog has.
    public var wantedSkipped = 0

    public init(
        copiesAdded: Int = 0, copiesUpdated: Int = 0, copiesUnchanged: Int = 0, copiesSkipped: Int = 0,
        collectionsAdded: Int = 0, collectionsUpdated: Int = 0, alertsAdded: Int = 0, alertsUnchanged: Int = 0,
        alertsSkipped: Int = 0, wantedAdded: Int = 0, wantedSkipped: Int = 0
    ) {
        self.copiesAdded = copiesAdded
        self.copiesUpdated = copiesUpdated
        self.copiesUnchanged = copiesUnchanged
        self.copiesSkipped = copiesSkipped
        self.collectionsAdded = collectionsAdded
        self.collectionsUpdated = collectionsUpdated
        self.alertsAdded = alertsAdded
        self.alertsUnchanged = alertsUnchanged
        self.alertsSkipped = alertsSkipped
        self.wantedAdded = wantedAdded
        self.wantedSkipped = wantedSkipped
    }

    public var hasAlerts: Bool { alertsAdded + alertsUnchanged + alertsSkipped > 0 }
}

public enum BackupFileType: String, Sendable, Hashable, CaseIterable {
    case json = "JSON"
    case csv = "CSV"
}

/// A parsed backup file of either type.
public struct ParsedBackup: Sendable, Hashable {
    public var type: BackupFileType
    public var data: BackupData
    /// CSV only: copy uuid → names of the custom collections it belongs to.
    public var collectionNamesByCopy: [String: [String]]
}

public enum BackupFile {
    /// Far above any real collection (10,000 copies export to about 5 MB of JSON), far below what fills memory.
    public static let maxImportBytes = 50 * 1024 * 1024

    /// The file's text, refused before decoding when it is over `max` bytes (#127). Invalid UTF-8 is replaced.
    public static func text(_ data: Data, max: Int = maxImportBytes) throws -> String {
        if data.count > max { throw BackupFormatError("File is larger than \(max / (1024 * 1024)) MB") }
        return String(decoding: data, as: UTF8.self)
    }

    /// The export of `data` in `type`, as the share sheet writes it (UTF-8).
    public static func export(_ data: BackupData, type: BackupFileType, exportedAt: Instant) -> String {
        switch type {
        case .json: return BackupJSON.write(data, exportedAt: exportedAt)
        case .csv: return BackupCSV.write(data)
        }
    }

    /// Reads a JSON or CSV backup, told apart by content (file names and types are unreliable).
    public static func parse(_ text: String, now: Instant) throws -> ParsedBackup {
        let trimmed = text.unicodeScalars.drop { ["\u{FEFF}", " ", "\n", "\r", "\t"].contains($0) }
        if trimmed.first == "{" {
            return ParsedBackup(type: .json, data: try BackupJSON.read(text), collectionNamesByCopy: [:])
        }
        let csv = try BackupCSV.read(text, now: now)
        return ParsedBackup(type: .csv, data: csv.data, collectionNamesByCopy: csv.collectionNames)
    }
}

/// What the device has that an import must know: read by the store before planning (`CollectionStore.importState`).
public struct BackupImportState: Sendable, Hashable {
    /// Prints in the local catalog (before the backup's catalog rows fill gaps).
    public var knownCards: Set<CardKey>
    /// Local copies by uuid; at least those `referencedCopyUuids` names.
    public var copies: [String: OwnedCopyEntity]
    /// Local custom collections (all of them: CSV matches them by name).
    public var customCollections: [CollectionEntity]
    /// Local collections of any kind with a uuid the backup names.
    public var collectionsByUuid: [String: CollectionEntity]
    public var alertUuids: Set<String>
    public var wantedUuids: Set<String>
    public var wantedPrints: Set<CardKey>

    public init(
        knownCards: Set<CardKey>, copies: [String: OwnedCopyEntity], customCollections: [CollectionEntity],
        collectionsByUuid: [String: CollectionEntity]? = nil, alertUuids: Set<String>, wantedUuids: Set<String>,
        wantedPrints: Set<CardKey>
    ) {
        self.knownCards = knownCards
        self.copies = copies
        self.customCollections = customCollections
        self.collectionsByUuid = collectionsByUuid ?? Dictionary(customCollections.map { ($0.uuid, $0) }, uniquingKeysWith: { a, _ in a })
        self.alertUuids = alertUuids
        self.wantedUuids = wantedUuids
        self.wantedPrints = wantedPrints
    }

    /// The copy uuids a store must look up for `importState`: the file's copies and every membership's copies.
    public static func referencedCopyUuids(_ data: BackupData, collectionNamesByCopy: [String: [String]] = [:]) -> Set<String> {
        Set(data.copies.map(\.uuid)).union(data.memberships.values.joined()).union(collectionNamesByCopy.keys)
    }
}

/// The writes of an import, in the order the store applies them inside one transaction.
public struct BackupImportPlan: Sendable, Hashable {
    /// Catalog rows only fill gaps: a language pack's data wins over a backup's copy of it (insert if missing).
    public var setsIfMissing: [CardSetEntity] = []
    public var cardsIfMissing: [CardEntity] = []
    /// New copies (id 0).
    public var copyInserts: [OwnedCopyEntity] = []
    /// Replacements of local copies, with the local row id and `createdAt`.
    public var copyUpdates: [OwnedCopyEntity] = []
    /// New custom collections (id 0), from the JSON and named by the CSV.
    public var collectionInserts: [CollectionEntity] = []
    /// Replacements of local collections, with the local row id.
    public var collectionUpdates: [CollectionEntity] = []
    /// Memberships to add by uuids (insert IGNORE); none is ever removed.
    public var memberships: [MembershipUuids] = []
    public var alertInserts: [PriceAlertEntity] = []
    /// New wishlist entries (id 0).
    public var wantedInserts: [WantedCardEntity] = []
    public var result = ImportResult()

    public init() {}

    /// After applying: an import that added alerts must make sure their daily check is scheduled.
    public var schedulesAlertCheck: Bool { result.alertsAdded > 0 }
}

public enum BackupImportPlanner {
    public static func plan(
        _ data: BackupData, collectionNamesByCopy: [String: [String]] = [:], state: BackupImportState, now: Instant,
        newUUID makeUUID: () -> String = newUUID
    ) -> BackupImportPlan {
        var plan = BackupImportPlan()
        plan.setsIfMissing = data.sets
        plan.cardsIfMissing = data.cards
        let known = state.knownCards.union(data.cards.map(\.key))

        // Copies by uuid, newer-or-equal file wins when the content differs.
        var copies = state.copies
        for copy in data.copies {
            guard known.contains(copy.cardKey) else {
                plan.result.copiesSkipped += 1
                continue
            }
            if let local = copies[copy.uuid] {
                if copy.updatedAt >= local.updatedAt && !copy.sameContent(as: local) {
                    var updated = copy
                    updated.id = local.id
                    updated.createdAt = local.createdAt
                    updated.updatedAt = merged(copy.updatedAt, local.updatedAt, now: now)
                    if local.id == 0, let i = plan.copyInserts.firstIndex(where: { $0.uuid == copy.uuid }) {
                        plan.copyInserts[i] = updated
                    } else {
                        plan.copyUpdates.append(updated)
                    }
                    copies[copy.uuid] = updated
                    plan.result.copiesUpdated += 1
                } else {
                    plan.result.copiesUnchanged += 1
                }
            } else {
                var inserted = copy
                inserted.id = 0
                plan.copyInserts.append(inserted)
                copies[copy.uuid] = inserted
                plan.result.copiesAdded += 1
            }
        }

        var collections = state.collectionsByUuid
        var custom = state.customCollections
        for collection in data.collections {
            if let local = collections[collection.uuid] {
                let changed = local.name != collection.name || local.description != collection.description
                    || local.coverCopyUuid != collection.coverCopyUuid
                if collection.updatedAt >= local.updatedAt && changed {
                    var updated = local
                    updated.name = collection.name
                    updated.description = collection.description
                    updated.coverCopyUuid = collection.coverCopyUuid
                    updated.updatedAt = merged(collection.updatedAt, local.updatedAt, now: now)
                    if local.id == 0, let i = plan.collectionInserts.firstIndex(where: { $0.uuid == local.uuid }) {
                        plan.collectionInserts[i] = updated
                    } else {
                        plan.collectionUpdates.append(updated)
                    }
                    collections[collection.uuid] = updated
                    custom = custom.map { $0.uuid == updated.uuid ? updated : $0 }
                    plan.result.collectionsUpdated += 1
                }
            } else {
                var inserted = collection
                inserted.id = 0
                inserted.kind = .custom
                plan.collectionInserts.append(inserted)
                collections[collection.uuid] = inserted
                custom.append(inserted)
                plan.result.collectionsAdded += 1
            }
        }
        for (collectionUuid, copyUuids) in data.memberships.sorted(by: { $0.key < $1.key }) where collections[collectionUuid] != nil {
            for copyUuid in copyUuids where copies[copyUuid] != nil {
                plan.memberships.append(MembershipUuids(collectionUuid: collectionUuid, copyUuid: copyUuid))
            }
        }

        // CSV names its collections: reuse a custom collection of that name (ignoring case), or create it.
        if !collectionNamesByCopy.isEmpty {
            var byName: [String: CollectionEntity] = [:]
            for c in custom { byName[c.name.lowercased()] = c }
            var order = data.copies.map(\.uuid).filter { collectionNamesByCopy[$0] != nil }
            order += collectionNamesByCopy.keys.filter { !order.contains($0) }.sorted()
            var done = Set<String>()
            for copyUuid in order where done.insert(copyUuid).inserted {
                guard copies[copyUuid] != nil, let names = collectionNamesByCopy[copyUuid] else { continue }
                for name in names {
                    let target: CollectionEntity
                    if let existing = byName[name.lowercased()] {
                        target = existing
                    } else {
                        target = CollectionEntity(uuid: makeUUID(), name: name, kind: .custom, updatedAt: now)
                        plan.collectionInserts.append(target)
                        byName[name.lowercased()] = target
                        plan.result.collectionsAdded += 1
                    }
                    plan.memberships.append(MembershipUuids(collectionUuid: target.uuid, copyUuid: copyUuid))
                }
            }
        }

        // Same rule as copies: an alert on a card nobody knows is skipped, not stored without its card.
        var alertUuids = state.alertUuids
        for alert in data.alerts {
            if !known.contains(CardKey(id: alert.cardId, language: alert.cardLanguage)) {
                plan.result.alertsSkipped += 1
            } else if alertUuids.insert(alert.uuid).inserted {
                plan.alertInserts.append(alert)
                plan.result.alertsAdded += 1
            } else {
                plan.result.alertsUnchanged += 1
            }
        }

        // Wishlist entries are added by uuid; the same print already wanted (another uuid) stays as it is.
        var wantedUuids = state.wantedUuids
        var wantedPrints = state.wantedPrints
        for wanted in data.wanted {
            if !known.contains(wanted.cardKey) {
                plan.result.wantedSkipped += 1
            } else if !wantedUuids.contains(wanted.uuid), wantedPrints.insert(wanted.cardKey).inserted {
                var inserted = wanted
                inserted.id = 0
                plan.wantedInserts.append(inserted)
                wantedUuids.insert(wanted.uuid)
                plan.result.wantedAdded += 1
            }
        }
        return plan
    }

    /// The `updatedAt` of a row the import changed: the file's when it is newer; when both are equal (a backup edited
    /// in a spreadsheet keeps the old timestamp) now, so the change still counts as the latest one for sync.
    static func merged(_ fromFile: Instant, _ local: Instant, now: Instant) -> Instant { fromFile > local ? fromFile : now }
}

extension OwnedCopyEntity {
    /// Equal apart from the row id and the timestamps.
    func sameContent(as other: OwnedCopyEntity) -> Bool {
        var a = self, b = other
        a.id = 0
        b.id = 0
        a.createdAt = .epoch
        b.createdAt = .epoch
        a.updatedAt = .epoch
        b.updatedAt = .epoch
        return a == b
    }
}
