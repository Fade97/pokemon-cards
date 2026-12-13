// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// A `PriceRepository` that answers `refresh` from a script and records the calls.
final class ScriptedPriceRepository: PriceRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var result: RefreshResult
    private var log: [(ids: Set<String>, force: Bool)] = []

    init(result: RefreshResult) { self.result = result }

    var refreshes: [(ids: Set<String>, force: Bool)] { lock.withLock { log } }

    func observeAll() -> AsyncStream<[String: [CachedPriceEntity]]> { AsyncStream { $0.finish() } }
    func observe(cardId: String) -> AsyncStream<[CachedPriceEntity]> { AsyncStream { $0.finish() } }
    func cached(cardId: String) async throws -> [CachedPriceEntity] { [] }

    func refresh(cardIds: Set<String>, force: Bool) async -> RefreshResult {
        lock.withLock {
            log.append((cardIds, force))
            return result
        }
    }
}

/// android `PriceAlertRepository`, `CachedCurrentPrices` and the schedule's KEEP policy.
final class PriceAlertRepositoryTests: XCTestCase {
    private var database: AppDatabase!
    private var store: GRDBPriceAlertStore!
    private let clock = TestClock()

    override func setUp() async throws {
        database = try inMemoryDatabase()
        store = GRDBPriceAlertStore(database: database)
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        func bump(_ name: String) { lock.withLock { counts[name, default: 0] += 1 } }
        subscript(name: String) -> Int { lock.withLock { counts[name] ?? 0 } }
    }

    private func makeRepository(_ calls: Calls, uuids: [String] = ["u-1", "u-2", "u-3"]) -> PriceAlertRepository {
        let remaining = PriceGuarded(uuids)
        return PriceAlertRepository(
            store: store,
            schedule: { calls.bump("schedule") },
            unschedule: { calls.bump("unschedule") },
            onFirstAlert: { calls.bump("firstAlert") },
            clock: clock.function,
            newUuid: { remaining.withValue { $0.isEmpty ? "extra" : $0.removeFirst() } }
        )
    }

    private func create(
        _ repository: PriceAlertRepository, cardId: String = "sv03.5-025", threshold: Int64 = 1000
    ) async throws -> Bool {
        try await repository.create(
            cardId: cardId, cardLanguage: "de", source: .cardmarket, variant: .normal, direction: .above,
            thresholdMinor: threshold, currency: "EUR"
        )
    }

    // MARK: Create and delete

    func testTheFirstAlertIsArmedSchedulesTheCheckAndAsksForNotifications() async throws {
        let calls = Calls()
        let repository = makeRepository(calls)

        let first = try await create(repository)

        XCTAssertTrue(first, "true: the user's first alert, the moment to ask for the permission")
        let saved = try await store.all()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.uuid, "u-1")
        XCTAssertEqual(saved.first?.armed, true)
        XCTAssertEqual(saved.first?.createdAt, clock.now)
        XCTAssertEqual(calls["schedule"], 1)
        XCTAssertEqual(calls["firstAlert"], 1)
    }

    func testTheSecondAlertDoesNotAskAgain() async throws {
        let calls = Calls()
        let repository = makeRepository(calls)

        _ = try await create(repository)
        let second = try await create(repository, cardId: "base1-4")

        XCTAssertFalse(second)
        XCTAssertEqual(calls["firstAlert"], 1, "the permission is asked once, when the first alert is created")
        XCTAssertEqual(calls["schedule"], 2)
    }

    func testAThresholdOfZeroOrLessIsRefusedAndNothingIsSaved() async throws {
        let calls = Calls()
        let repository = makeRepository(calls)
        for threshold: Int64 in [0, -5] {
            do {
                _ = try await create(repository, threshold: threshold)
                XCTFail("threshold \(threshold) should be refused")
            } catch {
                XCTAssertEqual(error as? PriceAlertError, .thresholdNotPositive)
            }
        }
        let count = try await store.count()
        XCTAssertEqual(count, 0)
        XCTAssertEqual(calls["schedule"], 0)
        XCTAssertEqual(calls["firstAlert"], 0, "no alert, no permission prompt")
    }

    func testDeletingTheLastAlertCancelsTheDailyCheck() async throws {
        let calls = Calls()
        let repository = makeRepository(calls)
        _ = try await create(repository)
        _ = try await create(repository, cardId: "base1-4")

        try await repository.delete(uuid: "u-1")
        XCTAssertEqual(calls["unschedule"], 0, "one alert is left")
        try await repository.delete(uuid: "u-2")
        XCTAssertEqual(calls["unschedule"], 1)
        let count = try await store.count()
        XCTAssertEqual(count, 0)
    }

    func testSyncScheduleFollowsWhetherAlertsExist() async throws {
        let calls = Calls()
        let repository = makeRepository(calls)

        try await repository.syncSchedule()
        XCTAssertEqual(calls["unschedule"], 1)
        XCTAssertEqual(calls["schedule"], 0)

        try await store.save(priceAlert())
        try await repository.syncSchedule()
        XCTAssertEqual(calls["schedule"], 1, "also after a restore or an app update")
    }

    func testObserveCardOnlyListsThatCardsAlerts() async throws {
        let calls = Calls()
        let repository = makeRepository(calls)
        _ = try await create(repository, cardId: "sv03.5-025")
        _ = try await create(repository, cardId: "base1-4")

        let all = try await first(repository.observeAll())
        let mine = try await first(repository.observeCard(cardId: "base1-4"))

        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(mine.map(\.cardId), ["base1-4"])
    }

    // MARK: The daily schedule keeps what is pending

    func testSchedulingKeepsAPendingRequestSoTheTimeDoesNotMove() async {
        let scheduler = FakeAlertScheduler(pending: true)
        await PriceAlerts.scheduleDaily(scheduler, clock: clock.function)
        XCTAssertTrue(scheduler.submissions.isEmpty, "ExistingPeriodicWorkPolicy.KEEP")
    }

    func testSchedulingRequestsTheNextSevenBerlinWhenNothingIsPending() async {
        let scheduler = FakeAlertScheduler(pending: false)
        await PriceAlerts.scheduleDaily(scheduler, clock: clock.function)
        // Now is 2026-11-17T10:00Z (11:00 Berlin): the next slot is the 18th, 07:00 CET.
        XCTAssertEqual(scheduler.submissions, [instant("2026-11-18T06:00:00Z")])
        await PriceAlerts.scheduleDaily(scheduler, clock: clock.function)
        XCTAssertEqual(scheduler.submissions.count, 1, "now it is pending")
    }

    func testTheBackgroundTaskIsTheOneInInfoPlist() {
        XCTAssertEqual(BGAlertScheduler.identifier, "de.fabianduerkop.foilark.alerts")
        // The identifier must be in the app's BGTaskSchedulerPermittedIdentifiers (project.yml), or registering it
        // would raise; `register` checks `isPermitted` and skips instead.
        XCTAssertFalse(BGAlertScheduler.isPermitted(bundle: Bundle(for: Self.self)), "a bundle that doesn't list it is not permitted")
    }

    // MARK: Current prices

    func testCurrentPricesForcePastTheCacheAndReadTheHeadlinePrices() async throws {
        let now = clock.now
        try await database.write {
            try CatalogDao($0).upsertPrices([
                cardmarketRow("sv03.5-025", variant: .normal, trend: 1234, fetchedAt: now),
                cardmarketRow("sv03.5-025", variant: .reverseHolo, trend: nil, fetchedAt: now),
                cardmarketRow("base1-4", trend: 500, fetchedAt: now),
            ])
        }
        let prices = ScriptedPriceRepository(result: .updated(cards: 1))
        let current = CachedCurrentPrices(prices: prices, database: database)

        let result = await current.fetch(cardIds: ["sv03.5-025"])

        XCTAssertEqual(prices.refreshes.map { $0.force }, [true], "the evening's cache is from before the night's import")
        XCTAssertEqual(prices.refreshes.map { $0.ids }, [["sv03.5-025"]])
        XCTAssertEqual(result, [PriceKey(cardId: "sv03.5-025", source: .cardmarket, variant: .normal): MarketPrice(amountMinor: 1234, currency: "EUR")])
    }

    func testCurrentPricesAreNilWhenTheRefreshFailed() async throws {
        let prices = ScriptedPriceRepository(result: .failed(cards: 0, reason: "offline"))
        let current = CachedCurrentPrices(prices: prices, database: database)
        let result = await current.fetch(cardIds: ["sv03.5-025"])
        XCTAssertNil(result, "the check changes nothing and tries again later")
    }

    func testAPartialRefreshCountsAsFailed() async throws {
        let prices = ScriptedPriceRepository(result: .failed(cards: 3, reason: "rate limited"))
        let current = CachedCurrentPrices(prices: prices, database: database)
        let result = await current.fetch(cardIds: ["sv03.5-025"])
        XCTAssertNil(result, "Android: any failure is null, never a check on half the prices")
    }
}
