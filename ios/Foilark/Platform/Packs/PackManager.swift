// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import Observation
import os

/// One at a time, in order: the sync lock (Android's `Mutex`) for the main actor. A waiter that is cancelled leaves
/// the queue with `CancellationError` (review d5a), and one granted after its cancellation skips its body.
@MainActor
final class SyncLock {
    private var locked = false
    private var nextTicket: UInt64 = 0
    private var waiters: [(ticket: UInt64, continuation: CheckedContinuation<Void, Error>)] = []

    func withLock<T>(_ body: @MainActor () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await body()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if !locked {
            locked = true
            return
        }
        nextTicket &+= 1
        let ticket = nextTicket
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append((ticket, continuation))
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(ticket) }
        }
    }

    private func cancelWaiter(_ ticket: UInt64) {
        // Already granted: the holder checks for cancellation itself.
        guard let index = waiters.firstIndex(where: { $0.ticket == ticket }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if waiters.isEmpty {
            locked = false
        } else {
            // The lock stays taken and passes to the next waiter.
            waiters.removeFirst().continuation.resume()
        }
    }
}

/// Brings the installed packs in line with the user's languages and the catalog (issue #39, docs/packs.md): full
/// packs or delta chains, every file checked, a model change switched in one step. One sync runs at a time. The
/// observable state is for the UI on the main actor; the file and network work runs in `PackSyncEngine`, off it.
/// Port of `PackManager.kt`.
@MainActor
@Observable
final class PackManager: PacksService {
    /// The "Use mobile data for language packs" key (`AppSettingsStore.Keys.packsOnMobileData`), read from any thread.
    nonisolated static let mobileDataKey = "packs_on_mobile_data"

    /// What is installed now: the value the recognition engine loads from.
    private(set) var installed: InstalledPacks
    /// The current sync and the progress of each language.
    private(set) var state = PackSyncState()
    /// The last catalog seen, for download sizes; nil before the first successful request.
    private(set) var catalog: PackCatalog?
    /// The languages the user chose, installed or not.
    private(set) var wanted: Set<String>

    /// Schedules `sync` in the background (`PackSyncCoordinator` in the app, nothing in tests).
    @ObservationIgnored var requestSync: @MainActor () -> Void

    @ObservationIgnored private let store: PackStore
    @ObservationIgnored private let prefs: PackPreferences
    @ObservationIgnored private let engine: PackSyncEngine
    @ObservationIgnored private let clock: @Sendable () -> Date
    @ObservationIgnored private let lock = SyncLock()

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PackManager")

    init(
        store: PackStore,
        prefs: PackPreferences,
        http: PackHttp,
        importer: (any PackCatalogImporting)? = nil,
        requestSync: @escaping @MainActor () -> Void = {},
        clock: @escaping @Sendable () -> Date = { Date() },
        freeSpace: (@Sendable () -> Int64?)? = nil
    ) {
        self.store = store
        self.prefs = prefs
        self.engine = PackSyncEngine(store: store, http: http, importer: importer, freeSpace: freeSpace)
        self.requestSync = requestSync
        self.clock = clock
        installed = store.installed
        wanted = prefs.wanted
        catalog = store.cachedCatalog().flatMap { try? PackCatalog.parse($0.body) }
    }

    // MARK: PacksService

    /// At least one language pack is on the device (Android `packs.installed.value.isEmpty == false`).
    var hasInstalledPacks: Bool { !installed.isEmpty }

    /// The first-run language picker was answered (with a choice or "Not now").
    var pickerDone: Bool {
        get { prefs.pickerDone }
        set { prefs.pickerDone = newValue }
    }

    // MARK: Catalog

    /// Asks the backend for a newer catalog (`If-None-Match`); a `304` keeps the stored one.
    @discardableResult
    func refreshCatalog() async throws -> PackCatalog {
        let fresh = try await engine.refreshCatalog()
        noteCatalog(fresh)
        return fresh
    }

    /// docs/packs.md, "Catalog polling": once a day, and when the user opens the language settings.
    func isPollDue() -> Bool {
        CatalogPolling.isDue(lastPolledAt: prefs.lastPolledAt, now: clock())
    }

    var lastPolledAt: Date? { prefs.lastPolledAt }

    private func noteCatalog(_ fresh: PackCatalog) {
        prefs.lastPolledAt = clock()
        catalog = fresh
    }

    // MARK: Languages

    /// Adds languages to the wanted set and schedules their download.
    func addLanguages(_ languages: some Collection<String>) {
        prefs.wanted.formUnion(languages)
        wanted = prefs.wanted
        // A new request: an earlier sync's failure must not hide that this one is waiting for a network.
        state.failed = false
        requestSync()
    }

    /// Removes a language and its pack right away. Its cards stay in the catalog: owned copies point to them.
    func removeLanguage(_ lang: String) async throws {
        try await lock.withLock {
            prefs.wanted.remove(lang)
            wanted = prefs.wanted
            try store.commit { $0.removedPacks.insert(lang) }
            installed = store.installed
            state.progress[lang] = nil
        }
    }

    /// A broken pack: mark it so the next sync downloads it in full, and schedule that sync.
    func repair(_ lang: String) {
        // Outside the sync lock, so no garbage collection here: the next sync cleans up.
        do {
            try store.commit(collectGarbage: false) { $0.addBroken.insert(lang) }
        } catch {
            Self.log.error("marking \(lang, privacy: .public) broken failed: \(String(describing: error), privacy: .public)")
        }
        installed = store.installed
        state.failed = false
        requestSync()
    }

    /// The scheduler stopped retrying after network errors: nothing is waiting any more until the next app start.
    func gaveUp() {
        state.failed = true
        state.progress = Self.settled(state.progress, failedReason: state.error ?? "network error")
    }

    /// Records what `PackLoader` found broken, so recognition skips it and the UI offers a fresh download. Only for the
    /// directories that were loaded: a sync that installed newer ones meanwhile is not marked by the old ones.
    func reportLoad(_ load: PackLoad) {
        if load.broken.isEmpty && !load.modelBroken { return }
        do {
            try store.commit(collectGarbage: false) { change in
                for lang in load.broken {
                    if let pack = load.from.packs[lang] { change.addBrokenIfActive[lang] = pack.dir }
                }
                if load.modelBroken { change.modelBrokenIfActive = load.from.model?.dir }
            }
        } catch {
            Self.log.error("recording a broken pack failed: \(String(describing: error), privacy: .public)")
        }
        installed = store.installed
    }

    // MARK: Sync

    /// One sync: catalog (from the network with `poll`, else the stored one), plan, downloads, checks, atomic switch,
    /// then the card catalog for every pack whose cards are not in it yet. Throws only `CancellationError`: the
    /// scheduler stopped the job, which leaves no progress behind.
    func sync(poll: Bool) async throws -> SyncOutcome {
        try await lock.withLock { try await runSync(poll: poll) }
    }

    private func runSync(poll: Bool) async throws -> SyncOutcome {
        // Nobody chose a language yet: the daily poll has nothing to update, so it doesn't touch the network.
        if prefs.wanted.isEmpty && store.installed.isEmpty { return .done }
        state = PackSyncState(running: true)
        let (events, continuation) = AsyncStream<PackSyncEvent>.makeStream()
        let consumer = Task { @MainActor in
            for await event in events { self.apply(event) }
        }
        let outcome: SyncOutcome
        do {
            outcome = try await engine.sync(
                poll: poll, wanted: prefs.wanted, cachedCatalog: catalog,
                report: PackSyncReporter { event in _ = continuation.yield(event) }
            )
        } catch {
            continuation.finish()
            await consumer.value
            installed = store.installed
            // The job was stopped (the network went away, the mobile data switch changed): not running any more, and
            // no frozen progress bars; the next sync starts its own.
            state.running = false
            state.progress = [:]
            throw error
        }
        continuation.finish()
        await consumer.value
        installed = store.installed
        state.running = false
        switch outcome {
        case .done:
            state.error = nil
            state.failed = false
            state.progress = Self.settled(state.progress, failedReason: nil)
        case let .retry(reason):
            state.error = reason
            state.failed = false
            state.progress = Self.settled(state.progress, failedReason: nil)
        case let .failed(reason):
            state.error = reason
            state.failed = true
            state.progress = Self.settled(state.progress, failedReason: reason)
        }
        return outcome
    }

    /// Puts installed packs that aren't in the card catalog yet into it, from the files on disk: no network, so an app
    /// update that stores more of a pack (`PackStore.catalogFormat`, set codes #241) takes effect at the next start
    /// instead of the next sync, which with every pack installed is only the daily poll.
    func fillCatalogFromInstalled() async throws {
        try await lock.withLock {
            do {
                try await engine.fillCatalog(report: PackSyncReporter { _ in })
                if state.error.map(PackSyncEngine.isCatalogImportReason) == true { state.error = nil }
            } catch {
                if PackSyncEngine.isCancellation(error) { throw CancellationError() }
                Self.log.error("filling the card catalog failed: \(String(describing: error), privacy: .public)")
                // Surfaced like a sync's reason; the next sync or start tries again from the files.
                state.error = PackSyncEngine.catalogImportReason(error)
            }
            installed = store.installed
        }
    }

    /// Installed languages whose cards aren't in the card catalog yet (see `InstalledPacks.catalogPending`).
    var catalogPending: Set<String> { installed.catalogPending }

    private func apply(_ event: PackSyncEvent) {
        switch event {
        case let .catalogRefreshed(fresh): noteCatalog(fresh)
        case let .progress(lang, progress): state.progress[lang] = progress
        case let .cleared(lang): state.progress[lang] = nil
        case .clearedAll: state.progress = [:]
        case let .failed(languages, reason):
            for lang in languages { state.progress[lang] = .failed(reason: reason) }
        case .installedChanged: installed = store.installed
        }
    }

    /// The progress a stopped sync leaves (#225): nothing downloads or installs any more. A language it left halfway is
    /// failed with `failedReason` when the sync failed for good, and otherwise drops back to waiting; failed ones stay.
    static func settled(_ progress: [String: LanguageProgress], failedReason: String?) -> [String: LanguageProgress] {
        var settled: [String: LanguageProgress] = [:]
        for (lang, value) in progress {
            if case .failed = value {
                settled[lang] = value
            } else if let failedReason {
                settled[lang] = .failed(reason: failedReason)
            }
        }
        return settled
    }
}
