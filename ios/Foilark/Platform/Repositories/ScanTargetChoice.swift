// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import GRDB
import Observation

/*
 * Port of android `data/scan/ScanTarget.kt`: the custom collection scans go into besides All Cards (#139), by its
 * uuid. The rules (`resolve`, `settingFor`, `shouldClear`) are FoilarkCore's `ScanTarget`; this file adds the database
 * half and the setting.
 */

extension ScanTarget {
    /// The target collection for `uuid`: nil, an unknown uuid (the collection was deleted) or a collection that isn't
    /// custom all mean All Cards only.
    static func resolve(_ uuid: String?, in db: Database) throws -> CollectionEntity? {
        guard let uuid, let collection = try CollectionDao(db).byUuid(uuid), collection.kind == .custom else { return nil }
        return collection
    }

    /// Puts `copyId` into the collection `uuid`; call inside the transaction that added the copy.
    static func addCopy(_ copyId: Int64, to uuid: String?, in db: Database) throws {
        guard let target = try resolve(uuid, in: db) else { return }
        try CollectionDao(db).addCopy(CollectionCopyCrossRef(collectionId: target.id, copyId: copyId))
    }
}

/// The user's scan target (#139): the setting, resolved to its collection. Android `ScanTargetChoice`.
@MainActor
final class ScanTargetChoice {
    private let database: AppDatabase
    private let settings: AppSettingsStore

    init(database: AppDatabase, settings: AppSettingsStore) {
        self.database = database
        self.settings = settings
    }

    /// Uuid of the chosen collection for `ScanRepository.addFromScan` and `ReviewQueueRepository.confirm`.
    var uuid: String? { settings.scanTargetCollection }

    /// The chosen collection, nil for All Cards only. Once the collection is deleted the setting goes back to All
    /// Cards, so the chip never names a collection that is gone. Kotlin `flatMapLatest` over the setting.
    func observe() -> AsyncStream<CollectionEntity?> {
        let settings = self.settings
        let database = self.database
        let uuids = MainActorObservation.values { settings.scanTargetCollection }
        return AsyncStream { continuation in
            let task = Task { @MainActor in
                var inner: Task<Void, Never>?
                for await uuid in uuids {
                    inner?.cancel()
                    guard let uuid else {
                        continuation.yield(nil)
                        continue
                    }
                    let collections = database.observeCollection(uuid: uuid)
                    inner = Task { @MainActor in
                        for await collection in collections {
                            if Task.isCancelled { return }
                            let resolved = collection?.kind == .custom ? collection : nil
                            continuation.yield(resolved)
                            if ScanTarget.shouldClear(uuid: uuid, resolved: resolved) { settings.clearScanTarget(uuid) }
                        }
                    }
                }
                inner?.cancel()
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Scans go into custom collection `collectionId` from now on; nil (or a collection that is gone or not custom)
    /// is All Cards only.
    func choose(_ collectionId: Int64?) async throws {
        let collection: CollectionEntity? = if let collectionId {
            try await database.read { try CollectionDao($0).byId(collectionId) }
        } else {
            nil
        }
        settings.scanTargetCollection = ScanTarget.settingFor(collection)
    }
}

/// A main-actor value as a stream: the current value first, then the new value after every change that Observation
/// reports (Kotlin `AppSettings.observe { … }` over a SharedPreferences listener). Equal values in a row are dropped.
@MainActor
enum MainActorObservation {
    static func values<T: Sendable & Equatable>(_ read: @escaping @MainActor () -> T) -> AsyncStream<T> {
        let (stream, continuation) = AsyncStream<T>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let loop = ObservationLoop(read: read, continuation: continuation)
        continuation.onTermination = { _ in Task { @MainActor in loop.finish() } }
        loop.track()
        return stream
    }

    @MainActor
    private final class ObservationLoop<T: Sendable & Equatable> {
        private let read: @MainActor () -> T
        private let continuation: AsyncStream<T>.Continuation
        private var last: T?
        private var finished = false

        init(read: @escaping @MainActor () -> T, continuation: AsyncStream<T>.Continuation) {
            self.read = read
            self.continuation = continuation
        }

        func track() {
            guard !finished else { return }
            // `onChange` runs before the new value is stored, so the next read waits for the main actor.
            let value = withObservationTracking { read() } onChange: { [weak self] in
                Task { @MainActor in self?.track() }
            }
            if value != last {
                last = value
                continuation.yield(value)
            }
        }

        func finish() { finished = true }
    }
}
