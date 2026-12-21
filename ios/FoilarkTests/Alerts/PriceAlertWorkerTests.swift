// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The notification system, the check state and the schedule as the alert tests need them.
final class FakeAlertNotifier: AlertNotifying, @unchecked Sendable {
    private let lock = NSLock()
    private var allowed: Bool
    private var undecided: Bool
    private var hits: [PriceAlertHit] = []
    private var requests = 0
    private var refused: Set<String> = []

    /// - Parameters:
    ///   - allowed: notifications can show.
    ///   - undecided: the system hasn't asked the user yet; `requestPermissionIfNeeded` then allows.
    init(allowed: Bool = true, undecided: Bool = false) {
        self.allowed = allowed
        self.undecided = undecided
    }

    var posted: [PriceAlertHit] { locked { hits } }

    /// The system refuses these alerts' notifications (by uuid) until `refuse` changes again.
    func refuse(_ uuids: Set<String>) { locked { refused = uuids } }
    var permissionRequests: Int { locked { requests } }

    func permitted() async -> Bool { locked { allowed } }

    func requestPermissionIfNeeded() async -> Bool {
        locked {
            requests += 1
            if undecided {
                undecided = false
                allowed = true
            }
            return allowed
        }
    }

    func post(_ posts: [PriceAlertHit]) async { _ = await deliver(posts) }

    func deliver(_ posts: [PriceAlertHit]) async -> Set<String> {
        locked {
            let accepted = posts.filter { !refused.contains($0.alert.uuid) }
            hits += accepted
            return Set(accepted.map(\.alert.uuid))
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

final class FakeAlertScheduler: AlertBackgroundScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Bool
    private var submitted: [Instant] = []
    private var cancelled = 0

    init(pending: Bool = false) { self.pending = pending }

    var submissions: [Instant] { locked { submitted } }
    var cancellations: Int { locked { cancelled } }

    func hasPendingRequest() async -> Bool { locked { pending } }

    func submit(earliestBegin: Instant) {
        locked {
            pending = true
            submitted.append(earliestBegin)
        }
    }

    func cancel() {
        locked {
            pending = false
            cancelled += 1
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

final class InMemoryCheckState: PriceAlertCheckState, @unchecked Sendable {
    private let lock = NSLock()
    private var last: Instant?
    private var attempts = 0

    init(lastCheck: Instant? = nil) { last = lastCheck }

    var lastCheck: Instant? { lock.withLock { last } }
    var failedAttempts: Int { lock.withLock { attempts } }
    func recordCheck(at instant: Instant) { lock.withLock { last = instant; attempts = 0 } }
    func recordFailedAttempt() { lock.withLock { attempts += 1 } }
    func resetAttempts() { lock.withLock { attempts = 0 } }
}

func priceAlert(
    _ uuid: String = "a-1", cardId: String = "sv03.5-025", direction: AlertDirection = .above, threshold: Int64 = 1000,
    armed: Bool = true, source: PriceSource = .cardmarket, variant: PriceVariant = .normal, currency: String = "EUR"
) -> PriceAlert {
    PriceAlert(
        uuid: uuid, cardId: cardId, cardLanguage: "de", source: source, variant: variant, direction: direction,
        thresholdMinor: threshold, currency: currency, createdAt: instant("2026-11-10T08:00:00Z"), armed: armed
    )
}

/// One Cardmarket price for `cardId`, as the check's price source answers it.
func eurPrices(_ minor: Int64, cardId: String = "sv03.5-025") -> [PriceKey: MarketPrice] {
    [PriceKey(cardId: cardId, source: .cardmarket, variant: .normal): MarketPrice(amountMinor: minor, currency: "EUR")]
}

/// android `PriceAlertWorker.doWork`: Pro and permission gates, the retry rule, and what a check records.
final class PriceAlertWorkerTests: XCTestCase {
    private var database: AppDatabase!
    private var store: GRDBPriceAlertStore!
    private let clock = TestClock() // 2026-11-17T10:00:00Z

    override func setUp() async throws {
        database = try inMemoryDatabase()
        store = GRDBPriceAlertStore(database: database)
    }

    private func makeWorker(
        pro: Bool = true, notifier: FakeAlertNotifier = FakeAlertNotifier(), state: InMemoryCheckState = InMemoryCheckState(),
        outbox: InMemoryPendingAlertNotifications? = nil,
        prices: @escaping @Sendable (Set<String>) async -> [PriceKey: MarketPrice]?
    ) -> PriceAlertWorker {
        let checker = PriceAlertChecker(store: store, prices: prices, clock: clock.function, outbox: outbox)
        return PriceAlertWorker(
            entitlements: FixedEntitlements(pro: pro, bearer: nil), notifier: notifier, checker: checker, state: state, clock: clock.function,
            outbox: outbox
        )
    }

    // MARK: Gates

    func testWithoutProNothingHappensAndTheAlertsStay() async throws {
        try await store.save(priceAlert())
        let asked = CallLog<Set<String>>()
        let notifier = FakeAlertNotifier()
        let worker = makeWorker(pro: false, notifier: notifier) { ids in _ = asked.begin(ids); asked.end(); return eurPrices(5000) }

        let outcome = await worker.run()

        XCTAssertEqual(outcome, .skipped(.notPro))
        XCTAssertTrue(asked.calls.isEmpty, "no price request without Pro")
        XCTAssertTrue(notifier.posted.isEmpty)
        let alerts = try await store.all()
        XCTAssertEqual(alerts.map(\.armed), [true], "kept, so they work again when Pro comes back")
    }

    func testWithoutTheNotificationPermissionTheAlertsStayArmed() async throws {
        try await store.save(priceAlert())
        let state = InMemoryCheckState()
        let worker = makeWorker(notifier: FakeAlertNotifier(allowed: false), state: state) { _ in eurPrices(5000) }

        let outcome = await worker.run()

        XCTAssertEqual(outcome, .skipped(.notificationsOff))
        let alerts = try await store.all()
        XCTAssertEqual(alerts.map(\.armed), [true], "a check would disarm alerts that nobody saw")
        XCTAssertNil(state.lastCheck)
    }

    // MARK: Checking

    func testAnAlertThatCrossesFiresOnceIsStoredDisarmedAndNotified() async throws {
        try await store.save(priceAlert("up", threshold: 1000))
        try await store.save(priceAlert("quiet", threshold: 5000))
        let notifier = FakeAlertNotifier()
        let state = InMemoryCheckState()
        let worker = makeWorker(notifier: notifier, state: state) { _ in eurPrices(1200) }

        let outcome = await worker.run()

        XCTAssertEqual(outcome, .checked(notified: 1))
        XCTAssertEqual(notifier.posted.map(\.alert.uuid), ["up"])
        XCTAssertEqual(notifier.posted.first?.price, MarketPrice(amountMinor: 1200, currency: "EUR"))
        let all = try await store.all()
        let stored = Dictionary(uniqueKeysWithValues: all.map { ($0.uuid, $0) })
        XCTAssertEqual(stored["up"]?.armed, false)
        XCTAssertEqual(stored["up"]?.triggeredAt, clock.now)
        XCTAssertEqual(stored["quiet"]?.armed, true)
        XCTAssertEqual(state.lastCheck, clock.now)

        let again = await worker.run()
        XCTAssertEqual(again, .checked(notified: 0), "one notification per real crossing")
        XCTAssertEqual(notifier.posted.count, 1)
    }

    func testTheCheckAsksForEveryAlertedCardOnce() async throws {
        try await store.save(priceAlert("a", cardId: "sv03.5-025"))
        try await store.save(priceAlert("b", cardId: "sv03.5-025", direction: .below, threshold: 100))
        try await store.save(priceAlert("c", cardId: "base1-4"))
        let asked = CallLog<Set<String>>()
        let worker = makeWorker { ids in _ = asked.begin(ids); asked.end(); return [:] }

        _ = await worker.run()

        XCTAssertEqual(asked.calls, [["sv03.5-025", "base1-4"]])
    }

    func testWithoutAlertsTheCheckRecordsItselfAndAsksForNothing() async throws {
        let asked = CallLog<Set<String>>()
        let state = InMemoryCheckState()
        let worker = makeWorker(state: state) { ids in _ = asked.begin(ids); asked.end(); return [:] }

        let outcome = await worker.run()

        XCTAssertEqual(outcome, .checked(notified: 0))
        XCTAssertTrue(asked.calls.isEmpty)
        XCTAssertEqual(state.lastCheck, clock.now)
    }

    // MARK: Retry

    func testUnavailablePricesRetryWithGrowingWaitsAndGiveUpOnTheFourthTry() async throws {
        try await store.save(priceAlert())
        let state = InMemoryCheckState()
        let worker = makeWorker(state: state) { _ in nil }

        let first = await worker.run()
        let second = await worker.run()
        let third = await worker.run()
        let fourth = await worker.run()

        XCTAssertEqual(first, .retry(afterSeconds: 900))
        XCTAssertEqual(second, .retry(afterSeconds: 1800))
        XCTAssertEqual(third, .retry(afterSeconds: 3600))
        XCTAssertEqual(fourth, .failed, "Android: runAttemptCount < 4 retries, then failure")
        XCTAssertEqual(state.failedAttempts, 0, "the next slot starts afresh")
        XCTAssertNil(state.lastCheck, "a failed check is not a check")
        let alerts = try await store.all()
        XCTAssertEqual(alerts.map(\.armed), [true])
    }

    func testASuccessAfterFailuresStartsTheCountAgain() async throws {
        try await store.save(priceAlert())
        let state = InMemoryCheckState()
        let available = PriceGuarded(false)
        let worker = makeWorker(state: state) { _ in available.withValue { $0 } ? eurPrices(10) : nil }

        _ = await worker.run()
        _ = await worker.run()
        XCTAssertEqual(state.failedAttempts, 2)
        available.withValue { $0 = true }
        let outcome = await worker.run()

        XCTAssertEqual(outcome, .checked(notified: 0))
        XCTAssertEqual(state.failedAttempts, 0)
        XCTAssertEqual(state.lastCheck, clock.now)
    }

    func testOnlySuccessfulOutcomesCompleteTheBackgroundTask() {
        XCTAssertTrue(PriceAlertRunOutcome.checked(notified: 2).succeeded)
        XCTAssertTrue(PriceAlertRunOutcome.skipped(.notPro).succeeded)
        XCTAssertFalse(PriceAlertRunOutcome.retry(afterSeconds: 900).succeeded)
        XCTAssertFalse(PriceAlertRunOutcome.failed.succeeded)
    }

    // MARK: Outbox (iOS, review d5a)

    func testARefusedNotificationStaysPendingAndGoesOutOnTheNextForeground() async throws {
        try await store.save(priceAlert("up", threshold: 1000))
        try await store.save(priceAlert("also", threshold: 900))
        let notifier = FakeAlertNotifier()
        notifier.refuse(["up"])
        let outbox = InMemoryPendingAlertNotifications()
        let state = InMemoryCheckState()
        let worker = makeWorker(notifier: notifier, state: state, outbox: outbox) { _ in eurPrices(1200) }

        let outcome = await worker.run()

        XCTAssertEqual(outcome, .checked(notified: 1), "one refusal doesn't stop the other notification")
        XCTAssertEqual(notifier.posted.map(\.alert.uuid), ["also"])
        let waiting = try await outbox.pending()
        XCTAssertEqual(waiting.map(\.alert.uuid), ["up"], "disarmed, but its notification is still owed")
        let alerts = try await store.all()
        XCTAssertEqual(alerts.map(\.armed), [false, false])

        notifier.refuse([])
        let foreground = await worker.runIfDue()
        XCTAssertEqual(foreground, .skipped(.notDue))
        XCTAssertEqual(notifier.posted.map(\.alert.uuid), ["also", "up"])
        let left = try await outbox.pending()
        XCTAssertTrue(left.isEmpty)
    }

    func testAForegroundRetryIsScheduledLikeABackgroundOne() async throws {
        try await store.save(priceAlert())
        let scheduler = FakeAlertScheduler()
        let notifier = FakeAlertNotifier()
        let worker = makeWorker(notifier: notifier) { _ in nil }
        let alerts = PriceAlerts(store: store, scheduler: scheduler, notifier: notifier, worker: worker, clock: clock.function)

        await alerts.appDidBecomeActive()

        XCTAssertEqual(scheduler.submissions.last, clock.now.plus(seconds: 900), "the slot's retry is kept, not dropped")
    }

    func testImportedArmedAlertsScheduleTheCheckAndAskForNotifications() async throws {
        try await store.save(priceAlert())
        let scheduler = FakeAlertScheduler()
        let notifier = FakeAlertNotifier(allowed: false, undecided: true)
        let worker = makeWorker(notifier: notifier) { _ in [:] }
        let alerts = PriceAlerts(store: store, scheduler: scheduler, notifier: notifier, worker: worker, clock: clock.function)

        await alerts.alertsImported()

        XCTAssertEqual(scheduler.submissions.count, 1)
        XCTAssertEqual(notifier.permissionRequests, 1)
    }

    func testImportedFiredAlertsOnlyDoNotAsk() async throws {
        try await store.save(priceAlert(armed: false))
        let notifier = FakeAlertNotifier(allowed: false, undecided: true)
        let alerts = PriceAlerts(
            store: store, scheduler: FakeAlertScheduler(), notifier: notifier, worker: makeWorker(notifier: notifier) { _ in [:] },
            clock: clock.function
        )

        await alerts.alertsImported()

        XCTAssertEqual(notifier.permissionRequests, 0)
    }

    func testTheFileOutboxSurvivesARestartAndReplacesByAlert() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = FilePendingAlertNotifications(url: url)
        try await first.add([PriceAlertHit(alert: priceAlert("a"), price: MarketPrice(amountMinor: 1, currency: "EUR"))])
        try await first.add([PriceAlertHit(alert: priceAlert("a"), price: MarketPrice(amountMinor: 2, currency: "EUR")),
                             PriceAlertHit(alert: priceAlert("b"), price: MarketPrice(amountMinor: 3, currency: "EUR"))])

        let reopened = FilePendingAlertNotifications(url: url)
        let pending = try await reopened.pending()
        XCTAssertEqual(pending.map(\.alert.uuid), ["a", "b"])
        XCTAssertEqual(pending.first?.price.amountMinor, 2)
        try await reopened.remove(uuids: ["a", "b"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: On foreground

    func testRunIfDueSkipsWhenTheLastSlotWasChecked() async throws {
        try await store.save(priceAlert())
        let asked = CallLog<Set<String>>()
        // 10:00Z on the 17th: the last slot was 06:00Z, and the last check was after it.
        let state = InMemoryCheckState(lastCheck: instant("2026-11-17T06:30:00Z"))
        let worker = makeWorker(state: state) { ids in _ = asked.begin(ids); asked.end(); return eurPrices(10) }

        let outcome = await worker.runIfDue()

        XCTAssertEqual(outcome, .skipped(.notDue))
        XCTAssertTrue(asked.calls.isEmpty)
    }

    func testRunIfDueChecksWhenASlotPassedWithoutOne() async throws {
        try await store.save(priceAlert())
        let state = InMemoryCheckState(lastCheck: instant("2026-11-16T07:00:00Z"))
        let worker = makeWorker(state: state) { _ in eurPrices(1500) }

        let outcome = await worker.runIfDue()

        XCTAssertEqual(outcome, .checked(notified: 1))
        let again = await worker.runIfDue()
        XCTAssertEqual(again, .skipped(.notDue), "the check just made is the slot's")
    }

    func testRunIfDueFirstTimeChecksRightAway() async throws {
        let worker = makeWorker { _ in [:] }
        let outcome = await worker.runIfDue()
        XCTAssertEqual(outcome, .checked(notified: 0))
    }

    func testRunIgnoresWhetherACheckIsDue() async throws {
        try await store.save(priceAlert())
        let state = InMemoryCheckState(lastCheck: instant("2026-11-17T09:00:00Z"))
        let worker = makeWorker(state: state) { _ in eurPrices(10) }

        let outcome = await worker.run()

        XCTAssertEqual(outcome, .checked(notified: 0), "the background task and the debug button always check")
    }

    func testRunsNeverOverlap() async throws {
        try await store.save(priceAlert())
        let asked = CallLog<Set<String>>()
        let state = InMemoryCheckState()
        let worker = makeWorker(state: state) { ids in
            _ = asked.begin(ids)
            try? await Task.sleep(nanoseconds: 40_000_000)
            asked.end()
            return eurPrices(10)
        }

        async let one = worker.runIfDue()
        async let two = worker.runIfDue()
        let outcomes = await [one, two]

        XCTAssertEqual(asked.maxInFlight, 1)
        XCTAssertEqual(asked.calls.count, 1, "the second caller waits, then finds the first one's check done")
        XCTAssertEqual(outcomes.filter { $0 == .skipped(.notDue) }.count, 1)
        XCTAssertEqual(outcomes.filter { $0 == .checked(notified: 0) }.count, 1)
    }
}
