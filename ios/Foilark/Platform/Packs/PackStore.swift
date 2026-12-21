// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore

/// A change of the active state. Port of `PackStore.Change`; `packs` maps a language to its new directory,
/// `removedPacks` drops languages.
struct PackStoreChange {
    var model: URL?
    var packs: [String: URL] = [:]
    var removedPacks: Set<String> = []
    var replaceAllPacks = false
    var clearBroken: Set<String> = []
    var addBroken: Set<String> = []
    var modelBroken: Bool?
    var catalogFilled: [String: String] = [:]
    /// Marks a language broken only if its directory is still this one.
    var addBrokenIfActive: [String: URL] = [:]
    /// Marks the model broken only if it is still the one in this directory.
    var modelBrokenIfActive: URL?
}

/// Packs on disk, in Application Support, excluded from the backup (they can be downloaded again):
///
/// ```
/// <root>/state.json                 which model and pack directories are active (replaced atomically)
/// <root>/models/<id>-<n>/           embedder.tflite, corners.tflite, model.json
/// <root>/langs/<lang>-<v>-<n>/      cards.json.gz, index.bin, pack.json
/// <root>/downloads/                 verified and partial downloads (resumable)
/// <root>/catalog.json, catalog.etag the last catalog and its ETag
/// ```
///
/// New packs are written into fresh directories and only become active when state.json points to them, so a crash
/// or a failed check never leaves a half-written pack in use. Directories state.json doesn't name are deleted.
/// Port of `PackStore.kt`.
final class PackStore: @unchecked Sendable {
    /// What a catalog import writes. Raise it when the importer starts to store more of a pack, so every installed
    /// pack is imported again once. 2: set codes (#241).
    static let catalogFormat = 2

    let root: URL
    let downloadDir: URL
    private let stateFile: URL
    private let catalogFile: URL
    private let etagFile: URL
    private let modelsDir: URL
    private let langsDir: URL
    private let lock = NSLock()
    private var current: InstalledPacks = .empty

    /// `Application Support/Foilark/packs`.
    static func defaultRoot() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Foilark", isDirectory: true)
            .appendingPathComponent("packs", isDirectory: true)
    }

    init(root: URL) {
        self.root = root
        downloadDir = root.appendingPathComponent("downloads", isDirectory: true)
        stateFile = root.appendingPathComponent("state.json")
        catalogFile = root.appendingPathComponent("catalog.json")
        etagFile = root.appendingPathComponent("catalog.etag")
        modelsDir = root.appendingPathComponent("models", isDirectory: true)
        langsDir = root.appendingPathComponent("langs", isDirectory: true)
        ensureRoot()
        current = read()
    }

    /// The current snapshot.
    var installed: InstalledPacks {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// A lease on the directories of `snapshot`, for code that reads its files later (engine construction, a deferred
    /// Metal load). `PackLoader.load` takes one itself; hold it as long as anything built from the snapshot lives.
    func lease(_ snapshot: InstalledPacks) -> PackLease { PackLease(snapshot) }

    // MARK: Commit

    /// Applies the change atomically. With `collectGarbage` it also deletes directories the state no longer names;
    /// only a caller holding the sync lock may do that, or it would delete a pack a running sync has written but not
    /// committed yet.
    func commit(collectGarbage: Bool = true, _ build: (inout PackStoreChange) -> Void) throws {
        var change = PackStoreChange()
        build(&change)
        lock.lock()
        defer { lock.unlock() }
        let old = readState()
        var packs = change.replaceAllPacks ? [:] : old.packs
        for lang in change.removedPacks { packs[lang] = nil }
        for (lang, dir) in change.packs { packs[lang] = dir.lastPathComponent }
        let modelDir = change.model?.lastPathComponent ?? old.model
        let stillActive = Set(change.addBrokenIfActive.filter { packs[$0.key] == $0.value.lastPathComponent }.keys)
        let broken = old.broken.subtracting(change.clearBroken).union(change.addBroken).union(stillActive)
            .intersection(Set(packs.keys))
        let modelBroken: Bool
        if let explicit = change.modelBroken {
            modelBroken = explicit
        } else {
            let carried = old.modelBroken && change.model == nil
            let reported = change.modelBrokenIfActive != nil && change.modelBrokenIfActive?.lastPathComponent == modelDir
            modelBroken = carried || reported
        }
        let filled = old.catalogFilled.merging(change.catalogFilled) { _, new in new }
            .filter { packs[$0.key] == $0.value }
        let next = StateDocument(
            model: modelDir, packs: packs, broken: Set(broken), modelBroken: modelBroken, catalogFilled: filled,
            catalogFormat: Self.catalogFormat
        )
        try writeState(next)
        current = read()
        if collectGarbage { self.collectGarbage(next) }
    }

    /// Deletes directories that no state names, e.g. left over by a sync that was killed. Call before a sync.
    func cleanUp() {
        lock.lock()
        defer { lock.unlock() }
        collectGarbage(readState())
    }

    // MARK: Directories and files

    /// A new, empty directory for a pack; it becomes active only through `commit`.
    func newPackDir(lang: String, version: Int) throws -> URL {
        try makeDirectory(in: langsDir, name: "\(lang)-\(version)-\(Self.suffix())")
    }

    func newModelDir(id: String) throws -> URL {
        try makeDirectory(in: modelsDir, name: "\(id)-\(Self.suffix())")
    }

    /// Moves verified downloads of a full pack into `dir`; the files were checked against the catalog.
    func writePack(dir: URL, cardsFile: URL, indexFile: URL, meta: PackMeta) throws {
        try PackFileSystem.move(cardsFile, to: dir.appendingPathComponent(InstalledPack.cardsName))
        try PackFileSystem.move(indexFile, to: dir.appendingPathComponent(InstalledPack.indexName))
        try writeMeta(meta, in: dir)
    }

    /// Writes a pack rebuilt in memory (the end of a delta chain).
    func writePack(dir: URL, cardsData: Data, indexData: Data, meta: PackMeta) throws {
        try cardsData.write(to: dir.appendingPathComponent(InstalledPack.cardsName), options: .atomic)
        try indexData.write(to: dir.appendingPathComponent(InstalledPack.indexName), options: .atomic)
        try writeMeta(meta, in: dir)
    }

    func writeModel(dir: URL, model: InstalledModel, embedder: URL, corners: URL?) throws {
        try PackFileSystem.move(embedder, to: dir.appendingPathComponent(InstalledModel.embedderName))
        if let corners { try PackFileSystem.move(corners, to: dir.appendingPathComponent(InstalledModel.cornersName)) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(model.document).write(to: dir.appendingPathComponent(InstalledModel.metaName), options: .atomic)
    }

    /// Drops a directory that never became active.
    func discard(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    /// Removes downloads that are complete; partial ones stay for a resume.
    func clearDownloads(keepPartial: Bool = true) {
        let files = (try? FileManager.default.contentsOfDirectory(at: downloadDir, includingPropertiesForKeys: nil)) ?? []
        for file in files where !keepPartial || file.pathExtension != "part" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Catalog cache

    /// The stored catalog and its ETag, read as one pair (a save in another thread can't slip in between).
    func cachedCatalog() -> (body: Data, etag: String?)? {
        lock.withLock { readCatalog() }
    }

    /// Stores the catalog first and its ETag second, so an ETag never describes a catalog that isn't stored (a crash in
    /// between leaves a catalog without ETag: the next poll fetches it in full). Both under the store lock.
    func saveCatalog(body: Data, etag: String?) throws {
        try lock.withLock { try writeCatalog(body: body, etag: etag) }
    }

    /// `saveCatalog` only while the stored pair is still `expected` (what the request was based on, nil for none):
    /// a slower refresh can't put an older catalog or ETag over a newer one (review d5a). False when it was skipped.
    func saveCatalog(body: Data, etag: String?, ifStoredIs expected: (body: Data, etag: String?)?) throws -> Bool {
        try lock.withLock {
            let stored = readCatalog()
            guard stored?.body == expected?.body, stored?.etag == expected?.etag else { return false }
            try writeCatalog(body: body, etag: etag)
            return true
        }
    }

    private func readCatalog() -> (body: Data, etag: String?)? {
        guard PackFileSystem.exists(catalogFile), let body = try? Data(contentsOf: catalogFile) else { return nil }
        let etag = (try? String(contentsOf: etagFile, encoding: .utf8)).flatMap { $0.isEmpty ? nil : $0 }
        return (body, etag)
    }

    private func writeCatalog(body: Data, etag: String?) throws {
        ensureRoot()
        try? FileManager.default.removeItem(at: etagFile)
        try body.write(to: catalogFile, options: .atomic)
        if let etag { try Data(etag.utf8).write(to: etagFile, options: .atomic) }
    }

    // MARK: Disk space

    /// Bytes the volume can still give to files the user cares about; nil when the system doesn't say.
    func availableCapacity() -> Int64? {
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: State

    struct StateDocument: Codable, Equatable {
        var model: String?
        var packs: [String: String]
        var broken: Set<String>
        var modelBroken: Bool
        var catalogFilled: [String: String]
        var catalogFormat: Int

        static let empty = StateDocument(
            model: nil, packs: [:], broken: [], modelBroken: false, catalogFilled: [:], catalogFormat: PackStore.catalogFormat
        )

        enum CodingKeys: String, CodingKey {
            case model, packs, broken, modelBroken, catalogFilled, catalogFormat
        }

        init(
            model: String?, packs: [String: String], broken: Set<String>, modelBroken: Bool,
            catalogFilled: [String: String], catalogFormat: Int
        ) {
            self.model = model
            self.packs = packs
            self.broken = broken
            self.modelBroken = modelBroken
            self.catalogFilled = catalogFilled
            self.catalogFormat = catalogFormat
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            model = try fields.decodeIfPresent(String.self, forKey: .model)
            packs = try fields.decodeIfPresent([String: String].self, forKey: .packs) ?? [:]
            broken = Set(try fields.decodeIfPresent([String].self, forKey: .broken) ?? [])
            modelBroken = try fields.decodeIfPresent(Bool.self, forKey: .modelBroken) ?? false
            catalogFilled = try fields.decodeIfPresent([String: String].self, forKey: .catalogFilled) ?? [:]
            catalogFormat = try fields.decodeIfPresent(Int.self, forKey: .catalogFormat) ?? 1
        }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(model, forKey: .model)
            try fields.encode(packs, forKey: .packs)
            try fields.encode(broken.sorted(), forKey: .broken)
            try fields.encode(modelBroken, forKey: .modelBroken)
            try fields.encode(catalogFilled, forKey: .catalogFilled)
            try fields.encode(catalogFormat, forKey: .catalogFormat)
        }
    }

    private func readState() -> StateDocument {
        guard let data = try? Data(contentsOf: stateFile), var state = try? JSONDecoder().decode(StateDocument.self, from: data) else {
            return .empty
        }
        // A catalog filled by an older import lacks what the import writes now: fill it again from the installed packs.
        if state.catalogFormat < Self.catalogFormat { state.catalogFilled = [:] }
        return state
    }

    private func writeState(_ state: StateDocument) throws {
        ensureRoot()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(state).write(to: stateFile, options: .atomic)
    }

    private func read() -> InstalledPacks {
        let state = readState()
        let model = state.model.flatMap { name in
            try? InstalledModel.read(dir: modelsDir.appendingPathComponent(name, isDirectory: true))
        }
        var packs: [String: InstalledPack] = [:]
        for (lang, name) in state.packs {
            let dir = langsDir.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(InstalledPack.metaName)),
                  let meta = try? JSONDecoder().decode(PackMeta.self, from: data) else { continue }
            packs[lang] = InstalledPack(meta: meta, dir: dir)
        }
        // A pack whose pack.json can't be read counts as broken, so the user is offered a fresh download.
        let unreadable = Set(state.packs.keys).subtracting(packs.keys)
        return InstalledPacks(
            model: model,
            packs: packs,
            broken: state.broken.union(unreadable),
            modelBroken: state.modelBroken || (state.model != nil && model == nil),
            catalogFilled: state.catalogFilled
        )
    }

    /// Leased directories (an engine still uses them) survive; the next collection after the lease ends takes them.
    private func collectGarbage(_ state: StateDocument) {
        let fileManager = FileManager.default
        let models = (try? fileManager.contentsOfDirectory(at: modelsDir, includingPropertiesForKeys: nil)) ?? []
        for dir in models where dir.lastPathComponent != state.model && !PackLeases.shared.isLeased(dir) {
            try? fileManager.removeItem(at: dir)
        }
        let active = Set(state.packs.values)
        let langs = (try? fileManager.contentsOfDirectory(at: langsDir, includingPropertiesForKeys: nil)) ?? []
        for dir in langs where !active.contains(dir.lastPathComponent) && !PackLeases.shared.isLeased(dir) {
            try? fileManager.removeItem(at: dir)
        }
    }

    private func writeMeta(_ meta: PackMeta, in dir: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(meta).write(to: dir.appendingPathComponent(InstalledPack.metaName), options: .atomic)
    }

    private func makeDirectory(in parent: URL, name: String) throws -> URL {
        let dir = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Creates the root and keeps it out of iCloud and device backups.
    private func ensureRoot() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private static func suffix() -> String { String(UUID().uuidString.prefix(8)).lowercased() }
}

/// Directories in use by a loaded snapshot, counted per path, process-wide (the loader has no store at hand). Garbage
/// collection skips them (review d5a).
final class PackLeases: @unchecked Sendable {
    static let shared = PackLeases()

    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func isLeased(_ dir: URL) -> Bool { lock.withLock { counts[Self.key(dir), default: 0] > 0 } }

    fileprivate func acquire(_ keys: [String]) {
        lock.withLock { for key in keys { counts[key, default: 0] += 1 } }
    }

    fileprivate func release(_ keys: [String]) {
        lock.withLock {
            for key in keys {
                let left = counts[key, default: 0] - 1
                counts[key] = left > 0 ? left : nil
            }
        }
    }

    fileprivate static func key(_ dir: URL) -> String { dir.standardizedFileURL.resolvingSymlinksInPath().path }
}

/// Keeps a snapshot's model and pack directories from garbage collection until it is released or deinitialized.
final class PackLease: @unchecked Sendable {
    private let keys: [String]
    private let lock = NSLock()
    private var released = false

    init(_ snapshot: InstalledPacks) {
        let dirs = [snapshot.model?.dir].compactMap { $0 } + snapshot.packs.values.map(\.dir)
        keys = dirs.map(PackLeases.key)
        PackLeases.shared.acquire(keys)
    }

    /// Ends the lease now; the next garbage collection may delete the directories. Calling it again does nothing.
    func release() {
        let first = lock.withLock { () -> Bool in
            defer { released = true }
            return !released
        }
        if first { PackLeases.shared.release(keys) }
    }

    deinit { release() }
}
