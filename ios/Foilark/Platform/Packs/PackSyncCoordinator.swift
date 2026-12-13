// SPDX-License-Identifier: GPL-3.0-or-later
import BackgroundTasks
import Foundation
import FoilarkCore
import os

/// Runs `PackManager.sync` in the background of the app. Port of `PackSyncWorker.kt` (WorkManager):
///
/// - `enqueue`: a sync now, when the network rule allows (an unmetered network unless the user allowed mobile data).
///   A sync already waiting or running finishes first; this one follows it. After a network error it retries with an
///   exponential backoff (30 s, 60 s, ...) up to `maxAttempts` times, then `PackManager.gaveUp`.
/// - `schedulePolling`: the daily catalog poll as a `BGAppRefreshTask`.
/// - `applyNetworkSetting`: the mobile data switch changed; unfinished work starts over under the new rule.
///
/// - `appDidBecomeActive`: the foreground catch-up (review d5a). iOS may run the refresh task late or never; a due poll
///   runs when the app comes to the front, and a pending request is kept instead of pushed back.
///
/// While the app is in the foreground the queue runs in-process. In the background iOS gives a refresh task about 30 s,
/// so a big download advances by what it gets and resumes with `Range` next time.
@MainActor
final class PackSyncCoordinator {
    /// `BGTaskSchedulerPermittedIdentifiers` entry for the daily poll.
    nonisolated static let refreshIdentifier = "de.fabianduerkop.foilark.pack-sync"
    /// Android `MAX_ATTEMPTS`: eight retries after the first run.
    nonisolated static let maxAttempts = 8
    /// Android `setBackoffCriteria(EXPONENTIAL, 30, SECONDS)`.
    nonisolated static let backoffBase: TimeInterval = 30
    /// WorkManager's backoff ceiling: five hours.
    nonisolated static let backoffCeiling: TimeInterval = 5 * 60 * 60
    /// The soonest a refresh may start again, however old the last poll is.
    nonisolated static let minimumRefreshDelay: TimeInterval = 15 * 60

    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PackSyncCoordinator")

    private let manager: PackManager
    private let prefs: PackPreferences
    private let network: any PackNetworkGate
    private let defaults: UserDefaults
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let clock: @Sendable () -> Date
    private var queue: [Bool] = []
    private var worker: Task<Void, Never>?
    private(set) var backgroundRefreshRegistered = false
    /// Tests pass one; nil is `BGTaskScheduler`, used once the launch handler is registered.
    private let pollScheduler: (any PackPollScheduling)?

    init(
        manager: PackManager,
        preferences: PackPreferences,
        defaults: UserDefaults = .standard,
        network: any PackNetworkGate = PackNetworkMonitor(),
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        clock: @escaping @Sendable () -> Date = { Date() },
        pollScheduler: (any PackPollScheduling)? = nil
    ) {
        self.pollScheduler = pollScheduler
        self.manager = manager
        self.prefs = preferences
        self.defaults = defaults
        self.network = network
        self.sleep = sleep
        self.clock = clock
        manager.requestSync = { [weak self] in self?.enqueue() }
    }

    /// The mobile data switch (#137), read where the work happens.
    private var mobileData: @Sendable () -> Bool {
        let setting = PackMobileDataSetting(defaults: defaults)
        return { setting.isOn }
    }

    // MARK: Start

    /// What `MainActivity.schedulePackWork` does at start: the daily poll, the installed packs into the card catalog
    /// where it lacks them (after an update, #241), plus a sync now when the wanted languages are not all installed (a
    /// download that was interrupted, or packs to fetch again after a restore from a backup, which leaves them out).
    func start() {
        schedulePolling()
        Task { [manager] in try? await manager.fillCatalogFromInstalled() }
        let installed = manager.installed
        if manager.wanted != Set(installed.packs.keys) || !installed.broken.isEmpty || installed.modelBroken {
            enqueue()
        }
    }

    // MARK: Sync queue

    /// A sync now (when the network allows). A sync already running finishes first; this one follows it.
    func enqueue(poll: Bool = false) {
        queue.append(poll)
        startWorker()
    }

    /// Whether a sync is waiting for the network, running or between retries.
    var hasUnfinishedWork: Bool { worker != nil }

    /// The mobile data switch changed. The daily poll keeps its schedule. A sync that is waiting or running starts over
    /// under the new rule: one waiting for Wi-Fi can run now, one on mobile data stops and waits for Wi-Fi. Downloads
    /// resume with `Range`, so nothing is fetched twice. Without unfinished work there is nothing to move, and no sync
    /// is started.
    func applyNetworkSetting() async {
        schedulePolling()
        guard let running = worker else { return }
        running.cancel()
        await running.value
        queue = [false]
        startWorker()
    }

    private func startWorker() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.drain()
            guard let self else { return }
            worker = nil
            // Something was queued while the last one finished.
            if !Task.isCancelled, !queue.isEmpty { startWorker() }
        }
    }

    private func drain() async {
        while let poll = queue.first {
            guard await run(poll: poll) else { return }
            // The next refresh follows what this poll did: a day after a stored catalog, soon after a failure.
            if poll { schedulePolling() }
            if !queue.isEmpty { queue.removeFirst() }
        }
    }

    // MARK: Foreground

    /// On every `scenePhase == .active`: a poll that is due runs now (unless one is queued already); otherwise the
    /// refresh request is made only when none is pending, so a request that is due soon keeps its time.
    func appDidBecomeActive() {
        if manager.isPollDue() {
            if !queue.contains(true) { enqueue(poll: true) }
        } else {
            Task { await ensurePollScheduled() }
        }
    }

    /// Requests the daily refresh when none is pending.
    func ensurePollScheduled() async {
        guard let scheduler = activePollScheduler else { return }
        if await scheduler.hasPendingRequest() { return }
        schedulePolling()
    }

    private var activePollScheduler: (any PackPollScheduling)? {
        if let pollScheduler { return pollScheduler }
        return backgroundRefreshRegistered ? BGPackPollScheduler() : nil
    }

    /// One queued sync with its retries. False when it was cancelled.
    private func run(poll: Bool) async -> Bool {
        var runAttemptCount = 0
        while true {
            do {
                try await network.waitUntilAllowed(mobileData: mobileData)
                switch try await manager.sync(poll: poll) {
                case .done, .failed:
                    // Never retried: the sync state records the failure.
                    return true
                case .retry:
                    guard runAttemptCount < Self.maxAttempts else {
                        manager.gaveUp()
                        return true
                    }
                    runAttemptCount += 1
                    try await sleep(Self.backoff(afterAttempt: runAttemptCount))
                }
            } catch {
                return false
            }
        }
    }

    nonisolated static func backoff(afterAttempt attempt: Int) -> TimeInterval {
        min(backoffBase * pow(2, Double(max(0, attempt - 1))), backoffCeiling)
    }

    // MARK: Daily poll (BGAppRefreshTask)

    /// Both Info.plist keys the refresh task needs. Without them the app runs, but nothing polls in the background.
    nonisolated static func isBackgroundRefreshDeclared(info: [String: Any]?) -> Bool {
        let identifiers = info?["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? []
        let modes = info?["UIBackgroundModes"] as? [String] ?? []
        return identifiers.contains(refreshIdentifier) && modes.contains("fetch")
    }

    /// Registers the launch handler. Call it before the app finishes launching (`FoilarkApp.init`); registering an
    /// identifier the Info.plist doesn't declare raises, so it is skipped then.
    func registerBackgroundRefresh(info: [String: Any]? = Bundle.main.infoDictionary) {
        guard !backgroundRefreshRegistered else { return }
        guard Self.isBackgroundRefreshDeclared(info: info) else {
            Self.log.info("background refresh is not declared in Info.plist; the daily poll runs only while the app is open")
            return
        }
        backgroundRefreshRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshIdentifier, using: nil
        ) { task in
            let box = BackgroundTaskBox(task)
            Task { @MainActor in
                guard let coordinator = PackSyncCoordinator.current else {
                    box.task.setTaskCompleted(success: false)
                    return
                }
                coordinator.handleRefresh(box)
            }
        }
        if backgroundRefreshRegistered { PackSyncCoordinator.current = self }
    }

    /// The coordinator the launch handler reaches (there is one per app).
    private static var current: PackSyncCoordinator?

    /// Asks iOS for the next poll: a day after the last one (`CatalogPolling.interval`), but not sooner than
    /// `minimumRefreshDelay` from now. Replaces a pending request.
    func schedulePolling() {
        guard let scheduler = activePollScheduler else { return }
        scheduler.submit(earliestBegin: Self.nextPoll(lastPolledAt: prefs.lastPolledAt, now: clock()))
    }

    /// A day after the last poll, but not sooner than `minimumRefreshDelay` from `now`.
    nonisolated static func nextPoll(lastPolledAt: Date?, now: Date) -> Date {
        let due = (lastPolledAt ?? now).addingTimeInterval(CatalogPolling.interval)
        return max(due, now.addingTimeInterval(minimumRefreshDelay))
    }

    private func handleRefresh(_ box: BackgroundTaskBox) {
        schedulePolling()
        // The user's rule first: on mobile data without permission there is nothing to do now.
        guard network.isAllowed(mobileData: mobileData()) else {
            box.task.setTaskCompleted(success: true)
            return
        }
        let work = Task { @MainActor [manager] in
            do {
                _ = try await manager.sync(poll: true)
                // Rescheduled from the outcome: a stored catalog moved `lastPolledAt`, a failure did not.
                self.schedulePolling()
                box.task.setTaskCompleted(success: true)
            } catch {
                self.schedulePolling()
                box.task.setTaskCompleted(success: false)
            }
        }
        box.task.expirationHandler = { work.cancel() }
    }
}

/// Where the daily poll's wake-up is requested: `BGTaskScheduler` in the app, a recorder in tests.
protocol PackPollScheduling: Sendable {
    func hasPendingRequest() async -> Bool
    /// Requests the refresh not before `earliestBegin`, replacing a pending request.
    func submit(earliestBegin: Date)
}

/// `BGTaskScheduler` for `PackSyncCoordinator.refreshIdentifier`.
struct BGPackPollScheduler: PackPollScheduling {
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PackSyncCoordinator")

    func hasPendingRequest() async -> Bool {
        await BGTaskScheduler.shared.pendingTaskRequests().contains { $0.identifier == PackSyncCoordinator.refreshIdentifier }
    }

    func submit(earliestBegin: Date) {
        let request = BGAppRefreshTaskRequest(identifier: PackSyncCoordinator.refreshIdentifier)
        request.earliestBeginDate = earliestBegin
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Self.log.error("scheduling the pack poll failed: \(String(describing: error), privacy: .public)")
        }
    }
}

/// The "Use mobile data for language packs" switch, read from any thread (`UserDefaults` is thread-safe).
struct PackMobileDataSetting: @unchecked Sendable {
    let defaults: UserDefaults

    var isOn: Bool { defaults.bool(forKey: PackManager.mobileDataKey) }
}

/// `BGTask` is not `Sendable`; the system hands it to one handler that uses it from one place at a time.
private final class BackgroundTaskBox: @unchecked Sendable {
    let task: BGTask

    init(_ task: BGTask) { self.task = task }
}
