// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import FoilarkCore
import XCTest

@testable import Foilark

/// A network that is allowed or not, by hand.
private final class HandGate: PackNetworkGate, @unchecked Sendable {
    private let lock = NSLock()
    private var open: Bool

    init(open: Bool) { self.open = open }

    func setOpen(_ value: Bool) { lock.withLock { open = value } }
    var isOpen: Bool { lock.withLock { open } }

    func isAllowed(mobileData: Bool) -> Bool { isOpen }

    func waitUntilAllowed(mobileData: @escaping @Sendable () -> Bool) async throws {
        while !isOpen { try await Task.sleep(for: .milliseconds(5)) }
    }
}

private final class Sleeps: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []

    func add(_ value: TimeInterval) { lock.withLock { recorded.append(value) } }
    var all: [TimeInterval] { lock.withLock { recorded } }
}

/// Records refresh requests instead of asking `BGTaskScheduler`.
private final class RecordingPollScheduler: PackPollScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Bool
    private var submitted: [Date] = []

    init(pending: Bool = false) { self.pending = pending }

    var submissions: [Date] { lock.withLock { submitted } }
    func hasPendingRequest() async -> Bool { lock.withLock { pending } }
    func submit(earliestBegin: Date) { lock.withLock { pending = true; submitted.append(earliestBegin) } }
}

/// `PackSyncWorkerTest.kt` and the polling rules of `PackManager.kt` for the iOS scheduler.
@MainActor
final class PackCoordinatorTests: PackTestCase {
    private func makeCoordinator(gate: HandGate, sleeps: Sleeps = Sleeps()) -> PackSyncCoordinator {
        PackSyncCoordinator(
            manager: manager, preferences: prefs, defaults: defaults, network: gate,
            sleep: { sleeps.add($0) }, clock: { Date(timeIntervalSince1970: 1_794_916_800) }
        )
    }

    private func waitUntilIdle(_ coordinator: PackSyncCoordinator) async throws {
        for _ in 0..<1_000 where coordinator.hasUnfinishedWork { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(coordinator.hasUnfinishedWork, "the sync did not finish")
    }

    // MARK: Network rule (#137)

    func testNetworkRuleFollowsTheMobileDataSwitch() {
        // Without mobile data only an unmetered, unconstrained network passes (Android UNMETERED).
        XCTAssertTrue(PackNetworkRule.allows(satisfied: true, expensive: false, constrained: false, mobileData: false))
        XCTAssertFalse(PackNetworkRule.allows(satisfied: true, expensive: true, constrained: false, mobileData: false))
        XCTAssertFalse(PackNetworkRule.allows(satisfied: true, expensive: false, constrained: true, mobileData: false))
        // With it any connected network does (Android CONNECTED).
        XCTAssertTrue(PackNetworkRule.allows(satisfied: true, expensive: true, constrained: true, mobileData: true))
        XCTAssertFalse(PackNetworkRule.allows(satisfied: false, expensive: false, constrained: false, mobileData: true))
    }

    func testMobileDataIsOffByDefaultAndTheSyncReadsTheSwitch() {
        XCTAssertFalse(PackMobileDataSetting(defaults: defaults).isOn)
        defaults.set(true, forKey: "packs_on_mobile_data")
        XCTAssertTrue(PackMobileDataSetting(defaults: defaults).isOn)
        XCTAssertEqual(PackManager.mobileDataKey, AppSettingsStore.Keys.packsOnMobileData)
    }

    // MARK: Polling (docs/packs.md, "Catalog polling")

    func testThePollIsDueOnceAGoneByAndAfterTwentyHours() {
        let now = Date(timeIntervalSince1970: 1_794_916_800)
        XCTAssertTrue(CatalogPolling.isDue(lastPolledAt: nil, now: now))
        XCTAssertFalse(CatalogPolling.isDue(lastPolledAt: now.addingTimeInterval(-19 * 3600), now: now))
        XCTAssertTrue(CatalogPolling.isDue(lastPolledAt: now.addingTimeInterval(-20 * 3600), now: now))
        XCTAssertTrue(CatalogPolling.isDue(lastPolledAt: now.addingTimeInterval(60), now: now), "a clock set back polls again")
        XCTAssertTrue(manager.isPollDue())
    }

    // MARK: Retry and backoff (WorkManager: exponential from 30 s, eight retries)

    func testBackoffDoublesFromThirtySecondsUpToFiveHours() {
        XCTAssertEqual((1...6).map(PackSyncCoordinator.backoff(afterAttempt:)), [30, 60, 120, 240, 480, 960])
        XCTAssertEqual(PackSyncCoordinator.backoff(afterAttempt: 20), 5 * 3600)
        XCTAssertEqual(PackSyncCoordinator.maxAttempts, 8)
    }

    func testANetworkErrorIsRetriedWithBackoffThenTheCoordinatorGivesUp() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.status["catalog.json"] = 500
        manager.addLanguages(["en"])
        let sleeps = Sleeps()
        let coordinator = makeCoordinator(gate: HandGate(open: true), sleeps: sleeps)

        coordinator.enqueue(poll: true)
        try await waitUntilIdle(coordinator)

        XCTAssertEqual(sleeps.all, [30, 60, 120, 240, 480, 960, 1920, 3840])
        XCTAssertEqual(server.requests.count, 1 + PackSyncCoordinator.maxAttempts)
        XCTAssertTrue(manager.state.failed, "giving up marks the sync failed")
        XCTAssertTrue(installed.packs.isEmpty)
    }

    func testARetrySucceedsOnceTheServerAnswers() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        server.status["catalog.json"] = 500
        manager.addLanguages(["en"])
        let sleeps = Sleeps()
        let coordinator = PackSyncCoordinator(
            manager: manager, preferences: prefs, defaults: defaults, network: HandGate(open: true),
            sleep: { [server] seconds in
                sleeps.add(seconds)
                server?.status = [:]
            },
            clock: { Date() }
        )

        coordinator.enqueue()
        try await waitUntilIdle(coordinator)

        XCTAssertEqual(sleeps.all, [30])
        XCTAssertEqual(version("en"), 1)
        XCTAssertFalse(manager.state.failed)
    }

    func testAFailedSyncIsNotRetried() async throws {
        server.catalogOverride = "not json"
        manager.addLanguages(["en"])
        let sleeps = Sleeps()
        let coordinator = makeCoordinator(gate: HandGate(open: true), sleeps: sleeps)

        coordinator.enqueue()
        try await waitUntilIdle(coordinator)

        XCTAssertTrue(sleeps.all.isEmpty)
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertTrue(manager.state.failed)
    }

    // MARK: The queue

    func testRequestsQueueBehindTheOneThatWaitsForTheNetwork() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager.addLanguages(["en"])
        let gate = HandGate(open: false)
        let coordinator = makeCoordinator(gate: gate)

        coordinator.enqueue()
        coordinator.enqueue()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(coordinator.hasUnfinishedWork)
        XCTAssertTrue(server.requests.isEmpty, "nothing runs while the network rule says no")

        gate.setOpen(true)
        try await waitUntilIdle(coordinator)
        XCTAssertEqual(version("en"), 1)
        // The second request ran after the first: a catalog from the stored copy, no new downloads.
        XCTAssertEqual(server.paths().filter { $0 == "en/index-1.bin" }.count, 1)
    }

    func testTheNetworkSettingStartsWaitingWorkOverAndStartsNothingWithoutWork() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager.addLanguages(["en"])
        let gate = HandGate(open: false)
        let coordinator = makeCoordinator(gate: gate)

        // No unfinished work: nothing to move, and no sync is started.
        await coordinator.applyNetworkSetting()
        XCTAssertFalse(coordinator.hasUnfinishedWork)

        coordinator.enqueue()
        coordinator.enqueue()
        try await Task.sleep(for: .milliseconds(20))
        await coordinator.applyNetworkSetting()
        XCTAssertTrue(coordinator.hasUnfinishedWork, "the waiting sync starts over under the new rule")

        gate.setOpen(true)
        try await waitUntilIdle(coordinator)
        XCTAssertEqual(version("en"), 1)
    }

    func testAddingALanguageAsksForASync() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        let coordinator = makeCoordinator(gate: HandGate(open: true))
        XCTAssertFalse(coordinator.hasUnfinishedWork)

        manager.addLanguages(["en"])
        try await waitUntilIdle(coordinator)

        XCTAssertEqual(version("en"), 1)
    }

    func testStartSyncsWhatIsWantedButNotInstalled() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager.addLanguages(["en"])
        let coordinator = makeCoordinator(gate: HandGate(open: true))
        // A fresh container after a restore from a backup: the wish is stored, the pack is not.
        XCTAssertNotEqual(manager.wanted, Set(installed.packs.keys))

        coordinator.start()
        try await waitUntilIdle(coordinator)

        XCTAssertEqual(version("en"), 1)
        XCTAssertEqual(manager.wanted, Set(installed.packs.keys))

        // Everything installed and nothing broken: starting again syncs nothing.
        server.clearRequests()
        coordinator.start()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(coordinator.hasUnfinishedWork)
        XCTAssertTrue(server.requests.isEmpty)
    }

    // MARK: Background refresh

    func testTheRefreshTaskNeedsBothInfoPlistKeys() {
        let id = PackSyncCoordinator.refreshIdentifier
        XCTAssertEqual(id, "de.fabianduerkop.foilark.pack-sync")
        XCTAssertTrue(PackSyncCoordinator.isBackgroundRefreshDeclared(
            info: ["BGTaskSchedulerPermittedIdentifiers": [id], "UIBackgroundModes": ["fetch"]]
        ))
        XCTAssertFalse(PackSyncCoordinator.isBackgroundRefreshDeclared(info: ["BGTaskSchedulerPermittedIdentifiers": [id]]))
        XCTAssertFalse(PackSyncCoordinator.isBackgroundRefreshDeclared(info: ["UIBackgroundModes": ["fetch"]]))
        XCTAssertFalse(PackSyncCoordinator.isBackgroundRefreshDeclared(
            info: ["BGTaskSchedulerPermittedIdentifiers": ["other"], "UIBackgroundModes": ["fetch"]]
        ))
        XCTAssertFalse(PackSyncCoordinator.isBackgroundRefreshDeclared(info: nil))
    }

    // MARK: Foreground catch-up (review d5a)

    func testADuePollRunsOnForegroundAndTheNextOneFollowsItsOutcome() async throws {
        let model = server.publishModel("mnv3", modelBytes)
        server.publish(en1, model: model)
        manager.addLanguages(["en"])
        let now = Date(timeIntervalSince1970: 1_794_916_800) // the manager's clock too
        let scheduler = RecordingPollScheduler(pending: true)
        let coordinator = PackSyncCoordinator(
            manager: manager, preferences: prefs, defaults: defaults, network: HandGate(open: true),
            sleep: { _ in }, clock: { now }, pollScheduler: scheduler
        )
        XCTAssertTrue(manager.isPollDue())

        coordinator.appDidBecomeActive()
        coordinator.appDidBecomeActive() // a second foreground while it runs queues no second poll
        try await waitUntilIdle(coordinator)

        XCTAssertEqual(prefs.lastPolledAt, now, "the catalog was polled")
        XCTAssertEqual(version("en"), 1)
        XCTAssertEqual(scheduler.submissions, [now.addingTimeInterval(CatalogPolling.interval)], "a day after the stored catalog")
    }

    func testAFailedForegroundPollAsksAgainSoon() async throws {
        server.status["catalog.json"] = 404
        let now = Date(timeIntervalSince1970: 1_794_916_800)
        let lastPoll = now.addingTimeInterval(-2 * 86_400)
        prefs.lastPolledAt = lastPoll
        manager.addLanguages(["en"])
        let scheduler = RecordingPollScheduler()
        let coordinator = PackSyncCoordinator(
            manager: manager, preferences: prefs, defaults: defaults, network: HandGate(open: true),
            sleep: { _ in }, clock: { now }, pollScheduler: scheduler
        )

        coordinator.appDidBecomeActive()
        try await waitUntilIdle(coordinator)

        XCTAssertEqual(prefs.lastPolledAt, lastPoll, "nothing was stored")
        XCTAssertEqual(scheduler.submissions.last, now.addingTimeInterval(PackSyncCoordinator.minimumRefreshDelay))
    }

    func testANotDuePollKeepsAPendingRequestAndMakesOneWhenNoneIsPending() async throws {
        let now = Date(timeIntervalSince1970: 1_794_916_800)
        prefs.lastPolledAt = now.addingTimeInterval(-3600)
        let pending = RecordingPollScheduler(pending: true)
        let keeping = PackSyncCoordinator(
            manager: manager, preferences: prefs, defaults: defaults, network: HandGate(open: true),
            sleep: { _ in }, clock: { now }, pollScheduler: pending
        )
        await keeping.ensurePollScheduled()
        XCTAssertTrue(pending.submissions.isEmpty, "a pending request keeps its time")
        XCTAssertFalse(keeping.hasUnfinishedWork, "not due: nothing runs")

        let none = RecordingPollScheduler()
        let making = PackSyncCoordinator(
            manager: manager, preferences: prefs, defaults: defaults, network: HandGate(open: true),
            sleep: { _ in }, clock: { now }, pollScheduler: none
        )
        await making.ensurePollScheduled()
        XCTAssertEqual(none.submissions, [now.addingTimeInterval(CatalogPolling.interval - 3600)])
    }

    func testWithoutTheInfoPlistKeysTheAppRunsAndSchedulesNothing() {
        let coordinator = makeCoordinator(gate: HandGate(open: true))
        coordinator.registerBackgroundRefresh(info: [:])
        XCTAssertFalse(coordinator.backgroundRefreshRegistered)
        coordinator.schedulePolling() // must not touch BGTaskScheduler
        XCTAssertFalse(coordinator.backgroundRefreshRegistered)
    }
}
