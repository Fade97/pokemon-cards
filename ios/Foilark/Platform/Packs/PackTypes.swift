// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore

/// Progress of one language in the current sync. Port of `LanguageProgress` (Android `PackManager.kt`).
enum LanguageProgress: Equatable, Sendable {
    case downloading(done: Int64, total: Int64)
    case installing
    case failed(reason: String)
}

/// Port of `PackSyncState`.
struct PackSyncState: Equatable, Sendable {
    var running = false
    var progress: [String: LanguageProgress] = [:]
    /// Why the last sync stopped, e.g. no connection.
    var error: String?
    /// The last sync ended in `SyncOutcome.failed`: retrying the same files won't help, so nothing is "waiting".
    var failed = false
}

/// How a sync ended, for the scheduler. Port of `SyncOutcome`.
enum SyncOutcome: Equatable, Sendable {
    case done
    /// Network trouble: try again later; partial downloads are kept.
    case retry(reason: String)
    /// Retrying won't help (a pack that keeps failing its checks, a catalog format this app doesn't know).
    case failed(reason: String)
}

/// Network trouble (Android `IOException`): the sync ends in `SyncOutcome.retry`.
struct PackIOError: Error, Equatable, LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) { self.message = message }
}

/// The disk has no room for the download: retrying won't help until the user frees space.
struct PackStorageError: Error, Equatable, LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) { self.message = message }
}

/// Events the sync engine reports to the main-actor manager, in order.
enum PackSyncEvent: Sendable {
    /// A catalog came from the network (or a 304): it is the current one and the poll time is now.
    case catalogRefreshed(PackCatalog)
    case progress(language: String, LanguageProgress)
    /// The language's progress entry goes away (installed).
    case cleared(language: String)
    case clearedAll
    case failed(languages: [String], reason: String)
    /// A commit changed what is installed.
    case installedChanged
}

/// Where the engine reports to; a value, so the engine's closures can capture it.
struct PackSyncReporter: Sendable {
    let handler: @Sendable (PackSyncEvent) -> Void

    init(_ handler: @escaping @Sendable (PackSyncEvent) -> Void) { self.handler = handler }

    func callAsFunction(_ event: PackSyncEvent) { handler(event) }
}

extension PackMeta {
    /// The entry for an installed pack that was checked against `entry` (Android `PackMeta.of`).
    static func of(entry: PackEntry, cards: PackCards, dim: Int, indexSha256: String) throws -> PackMeta {
        guard let model = entry.model, let modelSha256 = entry.modelSha256 else {
            throw PackIntegrityException("\(entry.lang) names no model")
        }
        return PackMeta(
            lang: entry.lang, version: cards.version, model: model, dim: dim, cards: cards.indexedIds.count,
            modelSha256: modelSha256, indexSha256: indexSha256, keysSha256: cards.keysSha256(),
            metadataCards: cards.cards.count, sets: cards.sets.count
        )
    }
}

enum PackFileSystem {
    /// Bytes of a file, 0 when it isn't there. Read from the file system on every call: a `URL` caches its resource
    /// values, which would hand back the size from before a download wrote more.
    static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Size and modification time in milliseconds, fresh from the file system.
    static func stamp(of url: URL) -> (size: Int64, modifiedMilliseconds: Int64) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return (size, Int64((modified * 1000).rounded()))
    }

    static func exists(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    static func directorySize(_ url: URL) -> Int64 {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return items.reduce(0) { $0 + size(of: $1) }
    }

    /// Android `moveOrCopy`: a rename, and when that fails a copy and a delete.
    static func move(_ from: URL, to: URL) throws {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: to.path) { try fileManager.removeItem(at: to) }
        do {
            try fileManager.moveItem(at: from, to: to)
        } catch {
            try fileManager.copyItem(at: from, to: to)
            do { try fileManager.removeItem(at: from) } catch {
                throw PackIOError("Cannot remove \(from.lastPathComponent) after copying")
            }
        }
    }
}
