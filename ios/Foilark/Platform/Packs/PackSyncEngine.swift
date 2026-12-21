// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import os

/// The work of one sync, off the main actor: catalog, plan, downloads, checks, atomic switch, then the card catalog.
/// Port of the private parts of `PackManager.kt` (`run`, `switchModel`, `update`, `install*`, `downloadModel`,
/// `fillCatalog`). `PackManager` owns the sync lock and the observable state; this reports to it with events.
final class PackSyncEngine: Sendable {
    /// Room a sync keeps free on top of the files it downloads.
    static let freeSpaceMargin: Int64 = 32 * 1024 * 1024

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PackSync")

    let store: PackStore
    let http: PackHttp
    let importer: (any PackCatalogImporting)?
    /// Free bytes on the pack volume; nil when unknown (then nothing is checked).
    let freeSpace: @Sendable () -> Int64?
    /// The catalog request in flight, which concurrent refreshes join instead of racing it (review d5a).
    private let catalogRefresh = CatalogRefreshGate()

    init(
        store: PackStore, http: PackHttp, importer: (any PackCatalogImporting)? = nil,
        freeSpace: (@Sendable () -> Int64?)? = nil
    ) {
        self.store = store
        self.http = http
        self.importer = importer
        self.freeSpace = freeSpace ?? { [store] in store.availableCapacity() }
    }

    // MARK: Catalog

    /// Asks the backend for a newer catalog (`If-None-Match`); a `304` keeps the stored one. Refreshes that overlap
    /// (the language screen's and a sync's) share one request.
    func refreshCatalog() async throws -> PackCatalog {
        try await catalogRefresh.run { [self] in try await fetchCatalog() }
    }

    private func fetchCatalog() async throws -> PackCatalog {
        let cached = store.cachedCatalog()
        let cachedCatalog = cached.flatMap { try? PackCatalog.parse($0.body) }
        let etag = cachedCatalog == nil ? nil : cached?.etag
        switch try await http.fetchCatalog(etag: etag) {
        case .notModified:
            // A 304 confirms the version it was asked about, nothing newer: if the stored catalog changed meanwhile,
            // the stored one stands.
            if let current = store.cachedCatalog(), current.etag != etag || current.body != cached?.body,
               let stored = try? PackCatalog.parse(current.body) {
                return stored
            }
            guard let cachedCatalog else { throw PackIOError("Pack catalog: 304 without a stored catalog") }
            return cachedCatalog
        case let .fetched(body, newEtag):
            let catalog = try PackCatalog.parse(body)
            try Task.checkCancellation()
            // Catalog and ETag are committed together, and only over the pair this request started from.
            if try store.saveCatalog(body: body, etag: newEtag, ifStoredIs: cached) { return catalog }
            if let current = store.cachedCatalog(), let stored = try? PackCatalog.parse(current.body) { return stored }
            return catalog
        }
    }

    // MARK: Sync

    /// One sync: catalog (from the network with `poll`, else the stored one), plan, downloads, checks, atomic switch,
    /// then the card catalog for every pack whose cards are not in it yet. Throws only `CancellationError`.
    func sync(
        poll: Bool, wanted: Set<String>, cachedCatalog: PackCatalog?, report: PackSyncReporter
    ) async throws -> SyncOutcome {
        let outcome: SyncOutcome
        do {
            store.cleanUp()
            let catalog: PackCatalog
            if poll || cachedCatalog == nil {
                catalog = try await refreshCatalog()
                report(.catalogRefreshed(catalog))
            } else if let cachedCatalog {
                catalog = cachedCatalog
            } else {
                throw PackIOError("No pack catalog")
            }
            outcome = try await run(catalog, wanted: wanted, report: report)
        } catch {
            if Self.isCancellation(error) { throw CancellationError() }
            Self.log.error("pack sync failed: \(String(describing: error), privacy: .public)")
            let failed = Self.outcome(for: error)
            do { try await fillCatalog(report: report) } catch { Self.log.error("filling the card catalog failed: \(String(describing: error), privacy: .public)") }
            return failed
        }
        do { try await fillCatalog(report: report) } catch {
            if Self.isCancellation(error) { throw CancellationError() }
            Self.log.error("filling the card catalog failed: \(String(describing: error), privacy: .public)")
            // iOS (review d5a): the packs are verified on disk, but search and the collection don't know their cards
            // yet, so the sync is not done; the retry imports again from the files, without downloading.
            if outcome == .done { return .retry(reason: Self.catalogImportReason(error)) }
        }
        return outcome
    }

    /// The `SyncOutcome` reason of a failed card catalog import.
    static func catalogImportReason(_ error: Error) -> String { "\(catalogImportPrefix): \(message(error))" }

    static let catalogImportPrefix = "Card catalog import failed"

    /// Whether a sync's reason is a failed card catalog import, which no catalog notice explains.
    static func isCatalogImportReason(_ reason: String) -> Bool { reason.hasPrefix(catalogImportPrefix) }

    private func run(_ catalog: PackCatalog, wanted: Set<String>, report: PackSyncReporter) async throws -> SyncOutcome {
        let now = store.installed
        let plan = PackPlanner.plan(
            catalog: catalog, activeModel: now.model?.id, modelOk: !now.modelBroken,
            installed: now.packs.mapValues(\.meta), wanted: wanted, forceFull: now.broken
        )
        if !plan.remove.isEmpty {
            try store.commit { change in change.removedPacks.formUnion(plan.remove) }
            report(.installedChanged)
        }
        guard let model = plan.model else { return .done }
        for (lang, download) in plan.downloads.sorted(by: { $0.key < $1.key })
        where download.entry.modelSha256?.lowercased() != model.embedder.sha256.lowercased() {
            return .failed(reason: "\(lang): the catalog names a model whose file has another checksum")
        }
        try ensureFreeSpace(for: plan)
        if plan.modelChange { return try await switchModel(plan, model: model, report: report) }
        return try await update(plan, model: model, report: report)
    }

    /// A new model: everything is downloaded and checked first, then model and packs switch in one commit.
    private func switchModel(_ plan: SyncPlan, model: PackModel, report: PackSyncReporter) async throws -> SyncOutcome {
        var created: [URL] = []
        let languages = plan.downloads.keys.sorted()
        do {
            let modelDir = try await downloadModel(model, progressLanguage: languages.first, report: report)
            created.append(modelDir)
            var dirs: [String: URL] = [:]
            for lang in languages {
                guard let download = plan.downloads[lang] else { continue }
                let dir = try await installFull(download.entry, report: report)
                created.append(dir)
                dirs[lang] = dir
            }
            try store.commit { [dirs] change in
                change.model = modelDir
                change.replaceAllPacks = true
                for (lang, dir) in dirs { change.packs[lang] = dir }
                change.clearBroken.formUnion(dirs.keys)
            }
            report(.installedChanged)
            store.clearDownloads()
            report(.clearedAll)
            return .done
        } catch {
            // Keep the old model and packs working; the new files are thrown away (downloads stay for a resume).
            created.forEach(store.discard)
            if error is PackIntegrityException {
                report(.failed(languages: languages, reason: Self.message(error)))
            }
            throw error
        }
    }

    private func update(_ plan: SyncPlan, model: PackModel, report: PackSyncReporter) async throws -> SyncOutcome {
        let languages = plan.downloads.keys.sorted()
        if plan.downloadModel {
            let dir = try await downloadModel(model, progressLanguage: languages.first, report: report)
            do {
                try store.commit { change in
                    change.model = dir
                    change.modelBroken = false
                }
            } catch {
                store.discard(dir)
                throw error
            }
            report(.installedChanged)
        }
        var retry: String?
        var failed: String?
        for lang in languages {
            guard let download = plan.downloads[lang] else { continue }
            do {
                let dir = try await install(download, report: report)
                do {
                    try store.commit { change in
                        change.packs[lang] = dir
                        change.clearBroken.insert(lang)
                    }
                } catch {
                    store.discard(dir)
                    throw error
                }
                report(.installedChanged)
                report(.cleared(language: lang))
            } catch {
                if Self.isCancellation(error) { throw error }
                if Self.isIOError(error) {
                    Self.log.warning("downloading \(lang, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                    report(.failed(languages: [lang], reason: Self.message(error)))
                    retry = Self.message(error)
                } else if let integrity = error as? PackIntegrityException {
                    Self.log.warning("\(lang, privacy: .public) failed its checks: \(integrity.message, privacy: .public)")
                    report(.failed(languages: [lang], reason: integrity.message))
                    failed = integrity.message
                } else {
                    throw error
                }
            }
        }
        // Complete downloads of a language that failed on the network stay for the next attempt.
        if retry == nil { store.clearDownloads() }
        if let retry { return .retry(reason: retry) }
        if let failed { return .failed(reason: failed) }
        return .done
    }

    private func install(_ download: PackDownload, report: PackSyncReporter) async throws -> URL {
        switch download {
        case let .full(entry):
            return try await installFull(entry, report: report)
        case let .deltas(entry, chain):
            do {
                return try await installDeltas(entry, chain: chain, size: download.size, report: report)
            } catch {
                // docs/packs.md: a delta whose result differs is discarded and the full pack downloaded.
                if Self.isCancellation(error) || Self.isIOError(error) || error is PackStorageError { throw error }
                Self.log.warning("delta chain for \(entry.lang, privacy: .public) failed, downloading the full pack: \(String(describing: error), privacy: .public)")
                return try await installFull(entry, report: report)
            }
        }
    }

    private func installFull(_ entry: PackEntry, report: PackSyncReporter) async throws -> URL {
        guard let indexFile = entry.indexFile else { throw PackIntegrityException("\(entry.lang) has no index") }
        var finished: Int64 = 0
        let cardsURL = try await track(entry.lang, total: entry.size, finished: &finished, report: report) { progress in
            try await self.http.download(entry.cardsFile, onProgress: progress)
        }
        let indexURL = try await track(entry.lang, total: entry.size, finished: &finished, report: report) { progress in
            try await self.http.download(indexFile, onProgress: progress)
        }
        report(.progress(language: entry.lang, .installing))
        // The index stays a mapped file: it is only read for the checks and then moved into the pack directory.
        let content = try PackContent.load(
            entry: entry, cardsJsonGz: Data(contentsOf: cardsURL), index: Data(contentsOf: indexURL, options: .mappedIfSafe)
        )
        guard let indexSha256 = entry.indexSha256 else { throw PackIntegrityException("\(entry.lang) has no index checksum") }
        let meta = try PackMeta.of(entry: entry, cards: content.cardFile, dim: content.dim, indexSha256: indexSha256)
        let dir = try store.newPackDir(lang: entry.lang, version: entry.version)
        do {
            try store.writePack(dir: dir, cardsFile: cardsURL, indexFile: indexURL, meta: meta)
        } catch {
            store.discard(dir)
            throw error
        }
        return dir
    }

    /// Applies the chain step by step on the installed pack's files; each step is checked against its `result`. The
    /// installed pack stays untouched.
    private func installDeltas(_ entry: PackEntry, chain: [PackDelta], size: Int64, report: PackSyncReporter) async throws -> URL {
        guard let installed = store.installed.packs[entry.lang] else {
            throw PackIntegrityException("\(entry.lang) is not installed")
        }
        // An empty chain would hand the installed pack back unchanged.
        guard !chain.isEmpty else { throw PackIntegrityException("\(entry.lang): empty delta chain") }
        var content = try PackContent.parse(
            cardsJsonGz: Data(contentsOf: installed.cardsFile),
            index: Data(contentsOf: installed.indexFile, options: .mappedIfSafe), dim: installed.meta.dim
        )
        var finished: Int64 = 0
        for delta in chain {
            let cardsURL = try await track(entry.lang, total: size, finished: &finished, report: report) { progress in
                try await self.http.download(delta.cards, onProgress: progress)
            }
            var rowsData: Data?
            if let rowsFile = delta.index {
                let rowsURL = try await track(entry.lang, total: size, finished: &finished, report: report) { progress in
                    try await self.http.download(rowsFile, onProgress: progress)
                }
                rowsData = try Data(contentsOf: rowsURL, options: .mappedIfSafe)
            }
            report(.progress(language: entry.lang, .installing))
            content = try content.applyDelta(delta, cardsJsonGz: Data(contentsOf: cardsURL), rows: rowsData)
        }
        try content.verify(try Self.result(of: entry))
        guard content.version == entry.version else {
            throw PackIntegrityException("\(entry.lang): the delta chain ends at \(content.version), not \(entry.version)")
        }
        guard let indexSha256 = entry.indexSha256 else { throw PackIntegrityException("\(entry.lang) has no index checksum") }
        let meta = try PackMeta.of(entry: entry, cards: content.cardFile, dim: content.dim, indexSha256: indexSha256)
        let dir = try store.newPackDir(lang: entry.lang, version: entry.version)
        do {
            try store.writePack(dir: dir, cardsData: try content.cardFile.cardsJsonGz(), indexData: content.index, meta: meta)
        } catch {
            store.discard(dir)
            throw error
        }
        return dir
    }

    private func downloadModel(_ model: PackModel, progressLanguage: String?, report: PackSyncReporter) async throws -> URL {
        var finished: Int64 = 0
        func fetch(_ file: PackFile) async throws -> URL {
            guard let lang = progressLanguage else { return try await http.download(file) }
            return try await track(lang, total: model.size, finished: &finished, report: report) { progress in
                try await self.http.download(file, onProgress: progress)
            }
        }
        let embedder = try await fetch(model.embedder)
        var corners: URL?
        if let file = model.corners { corners = try await fetch(file) }
        let dir = try store.newModelDir(id: model.id)
        do {
            let installed = InstalledModel(
                id: model.id, dir: dir, dim: model.dim, embedderSha256: model.embedder.sha256,
                cornersSha256: model.corners?.sha256
            )
            try store.writeModel(dir: dir, model: installed, embedder: embedder, corners: corners)
        } catch {
            store.discard(dir)
            throw error
        }
        return dir
    }

    /// Download progress of one language over several files: `finished` is what earlier files add up to.
    private func track(
        _ lang: String, total: Int64, finished: inout Int64, report: PackSyncReporter,
        _ download: (@escaping @Sendable (Int64) -> Void) async throws -> URL
    ) async throws -> URL {
        report(.progress(language: lang, .downloading(done: finished, total: total)))
        let base = finished
        let file = try await download { done in
            report(.progress(language: lang, .downloading(done: base + done, total: total)))
        }
        finished += PackFileSystem.size(of: file)
        return file
    }

    // MARK: Card catalog

    /// Puts the cards of every installed pack that isn't in the card catalog yet into it (idempotent, crash-safe). A
    /// language whose import fails doesn't stop the others; the first failure is thrown once all were tried, and the
    /// failed ones stay out of `catalogFilled` (`InstalledPacks.catalogPending`) for the next attempt.
    func fillCatalog(report: PackSyncReporter) async throws {
        guard let importer, importer.isReady else { return }
        let now = store.installed
        var firstFailure: Error?
        for (lang, pack) in now.packs.sorted(by: { $0.key < $1.key }) {
            if now.catalogFilled[lang] == pack.dir.lastPathComponent || now.broken.contains(lang) { continue }
            do {
                try Task.checkCancellation()
                let content = try PackCards.parse(cardsJsonGz: Data(contentsOf: pack.cardsFile))
                try await importer.importPack(lang: lang, sets: content.sets, cards: content.cards)
                try store.commit(collectGarbage: false) { change in change.catalogFilled[lang] = pack.dir.lastPathComponent }
                report(.installedChanged)
            } catch {
                if Self.isCancellation(error) { throw error }
                Self.log.error("importing \(lang, privacy: .public) into the card catalog failed: \(String(describing: error), privacy: .public)")
                if firstFailure == nil { firstFailure = error }
            }
        }
        if let firstFailure { throw firstFailure }
    }

    // MARK: Checks

    private func ensureFreeSpace(for plan: SyncPlan) throws {
        guard let free = freeSpace() else { return }
        var needed: Int64 = plan.downloadModel ? (plan.model?.size ?? 0) : 0
        for download in plan.downloads.values {
            switch download {
            case let .full(entry): needed += entry.size
            // The chain's files, then the rebuilt pack next to the installed one.
            case let .deltas(entry, _): needed += download.size + entry.size
            }
        }
        guard needed == 0 || free >= needed + Self.freeSpaceMargin else {
            let megabytes = (needed + Self.freeSpaceMargin + 1_048_575) / 1_048_576
            throw PackStorageError("Not enough free storage for the language packs: \(megabytes) MB needed")
        }
    }

    /// The `result` a pack entry promises, in the shape `PackContent.verify` takes.
    private static func result(of entry: PackEntry) throws -> DeltaResult {
        var fields: [String: Any] = ["keysSha256": entry.keysSha256, "cards": entry.cards, "metadataCards": entry.metadataCards]
        if let indexSha256 = entry.indexSha256 { fields["indexSha256"] = indexSha256 }
        return try JSONDecoder().decode(DeltaResult.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    // MARK: Errors

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return (error as? URLError)?.code == .cancelled
    }

    /// Android `IOException`: a network error, or a file operation that failed other than for lack of space.
    static func isIOError(_ error: Error) -> Bool {
        if error is PackIOError { return true }
        if let url = error as? URLError { return url.code != .cancelled }
        if let cocoa = error as? CocoaError { return cocoa.code != .fileWriteOutOfSpace }
        return false
    }

    static func message(_ error: Error) -> String {
        if let url = error as? URLError {
            // Mobile data (or Low Data Mode) is off for packs: the request was refused before it left the phone.
            if url.networkUnavailableReason != nil { return "No Wi-Fi: language packs wait for an unmetered network" }
            return url.localizedDescription
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription { return description }
        return String(describing: error)
    }

    /// Android's catch chain in `PackManager.sync`.
    static func outcome(for error: Error) -> SyncOutcome {
        if let unsupported = error as? UnsupportedPackFormatException {
            return .failed(reason: "Unsupported pack catalog format \(unsupported.version.map(String.init) ?? "unknown")")
        }
        if let cocoa = error as? CocoaError, cocoa.code == .fileWriteOutOfSpace {
            return .failed(reason: "Not enough free storage for the language packs")
        }
        if isIOError(error) { return .retry(reason: message(error)) }
        // Integrity, storage, or a malformed catalog or pack file (bad JSON, missing field): retrying the same
        // bytes won't help.
        return .failed(reason: message(error))
    }
}

/// One catalog request at a time: a refresh that starts while one is in flight waits for that one's answer instead of
/// sending its own (review d5a). A waiter that is cancelled leaves at once with `CancellationError`; the request itself
/// is cancelled only when its last waiter left, and a refresh after that starts a fresh one.
final class CatalogRefreshGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var request: Task<Void, Never>?
    private var nextWaiter: UInt64 = 0
    private var waiters: [UInt64: CheckedContinuation<PackCatalog, Error>] = [:]

    func run(_ fetch: @escaping @Sendable () async throws -> PackCatalog) async throws -> PackCatalog {
        try Task.checkCancellation()
        let id: UInt64 = lock.withLock {
            nextWaiter &+= 1
            return nextWaiter
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PackCatalog, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters[id] = continuation
                if request == nil {
                    generation &+= 1
                    let mine = generation
                    request = Task { [self] in
                        let result: Result<PackCatalog, Error>
                        do { result = .success(try await fetch()) } catch { result = .failure(error) }
                        finish(mine, result)
                    }
                }
                lock.unlock()
            }
        } onCancel: { [self] in
            lock.lock()
            let continuation = waiters.removeValue(forKey: id)
            var orphan: Task<Void, Never>?
            if continuation != nil, waiters.isEmpty {
                // Nobody waits for this answer any more: stop it, and let the next refresh start its own.
                orphan = request
                request = nil
            }
            lock.unlock()
            continuation?.resume(throwing: CancellationError())
            orphan?.cancel()
        }
    }

    private func finish(_ finished: UInt64, _ result: Result<PackCatalog, Error>) {
        lock.lock()
        guard finished == generation, request != nil else {
            lock.unlock()
            return // abandoned: its waiters left already
        }
        let all = waiters
        waiters = [:]
        request = nil
        lock.unlock()
        for continuation in all.values { continuation.resume(with: result) }
    }
}
