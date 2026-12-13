// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// Port of android `data/alerts/PriceAlertsTest.kt`. The repository test (schedule while alerts exist) becomes a test
/// of `PriceAlert.new`; scheduling itself is the platform's.
final class PriceAlertsTests: XCTestCase {
    private let t0 = fxInstant("2026-11-18T06:00:00Z")

    private func alert(
        direction: AlertDirection = .above, threshold: Int64 = 1000, armed: Bool = true, uuid: String = "a-1",
        cardId: String = "sv03.5-025", source: PriceSource = .cardmarket, variant: PriceVariant = .normal, currency: String = "EUR"
    ) -> PriceAlert {
        PriceAlert(uuid: uuid, cardId: cardId, cardLanguage: "en", source: source, variant: variant, direction: direction,
                   thresholdMinor: threshold, currency: currency, createdAt: t0, armed: armed)
    }

    private func eur(_ minor: Int64) -> MarketPrice { MarketPrice(amountMinor: minor, currency: "EUR") }

    func testAboveFiresOnceAtOrOverTheThresholdAndDisarms() {
        let (next, fired) = PriceAlertRules.evaluate(alert(), price: eur(1000), now: t0)
        XCTAssertTrue(fired)
        XCTAssertFalse(next.armed)
        XCTAssertEqual(next.triggeredAt, t0)
    }

    func testAboveStaysQuietBelowTheThreshold() {
        let start = alert()
        let (next, fired) = PriceAlertRules.evaluate(start, price: eur(999), now: t0)
        XCTAssertFalse(fired)
        XCTAssertEqual(next, start)
    }

    func testBelowFiresAtOrUnderTheThresholdOnly() {
        let start = alert(direction: .below, threshold: 500)
        XCTAssertFalse(PriceAlertRules.evaluate(start, price: eur(501), now: t0).fired)
        XCTAssertTrue(PriceAlertRules.evaluate(start, price: eur(500), now: t0).fired)
        XCTAssertTrue(PriceAlertRules.evaluate(start, price: eur(120), now: t0).fired)
    }

    func testFiredStaysQuietWhileThePriceStaysAcross() {
        var fired = alert(armed: false)
        fired.triggeredAt = t0
        let (next, notified) = PriceAlertRules.evaluate(fired, price: eur(1500), now: t0.plus(days: 1))
        XCTAssertFalse(notified)
        XCTAssertEqual(next, fired)
    }

    func testFiredRearmsWithoutNotifyingOnceThePriceCrossesBack() {
        var fired = alert(armed: false)
        fired.triggeredAt = t0
        let (next, notified) = PriceAlertRules.evaluate(fired, price: eur(999), now: t0.plus(days: 1))
        XCTAssertFalse(notified)
        XCTAssertTrue(next.armed)
        XCTAssertEqual(next.triggeredAt, t0, "keeps when it last fired")
    }

    func testHoveringPriceNotifiesOncePerRealCrossing() {
        // Days: below, above, above, below, above, above → two notifications (day 2 and day 5).
        var current = alert()
        var firedOn: [Int] = []
        for (dayIndex, amount) in [990, 1010, 1020, 980, 1000, 1050].enumerated() {
            let (next, fired) = PriceAlertRules.evaluate(current, price: eur(Int64(amount)), now: t0.plus(days: Int64(dayIndex)))
            current = next
            if fired { firedOn.append(dayIndex) }
        }
        XCTAssertEqual(firedOn, [1, 4])
    }

    func testMissingPriceOrOtherCurrencyChangesNothing() {
        let armed = alert()
        let disarmed = alert(armed: false)
        XCTAssertEqual(PriceAlertRules.evaluate(armed, price: nil, now: t0).alert, armed)
        XCTAssertFalse(PriceAlertRules.evaluate(armed, price: nil, now: t0).fired)
        XCTAssertEqual(PriceAlertRules.evaluate(disarmed, price: nil, now: t0).alert, disarmed)
        XCTAssertEqual(PriceAlertRules.evaluate(armed, price: MarketPrice(amountMinor: 5000, currency: "USD"), now: t0).alert, armed)
    }

    // MARK: The check

    private final class FakeStore: PriceAlertStore, @unchecked Sendable {
        let alerts: FxLocked<[PriceAlert]>
        let updates = FxLocked(0)

        init(_ initial: [PriceAlert]) { alerts = FxLocked(initial) }

        func observeAll() -> AsyncStream<[PriceAlert]> {
            let value = alerts.get()
            return AsyncStream { $0.yield(value); $0.finish() }
        }

        func all() async throws -> [PriceAlert] { alerts.get() }
        func count() async throws -> Int { alerts.get().count }
        func save(_ alert: PriceAlert) async throws { alerts.update { $0 = $0.filter { $0.uuid != alert.uuid } + [alert] } }

        func update(_ changed: [PriceAlert]) async throws {
            updates.update { $0 += 1 }
            let byUuid = Dictionary(uniqueKeysWithValues: changed.map { ($0.uuid, $0) })
            alerts.update { $0 = $0.map { byUuid[$0.uuid] ?? $0 } }
        }

        func delete(uuid: String) async throws { alerts.update { $0 = $0.filter { $0.uuid != uuid } } }
    }

    func testCheckFetchesEveryAlertedCardOnceAndStoresOnlyChanges() async throws {
        let store = FakeStore([
            alert(threshold: 1000, uuid: "up"),
            alert(direction: .below, threshold: 500, uuid: "down"),
            alert(threshold: 30000, uuid: "us", cardId: "base1-4", source: .tcgplayer, variant: .holo, currency: "USD"),
        ])
        let asked = FxLocked<[Set<String>]>([])
        let checker = PriceAlertChecker(store: store, prices: { ids in
            asked.update { $0.append(ids) }
            return [
                PriceKey(cardId: "sv03.5-025", source: .cardmarket, variant: .normal): MarketPrice(amountMinor: 1200, currency: "EUR"),
                PriceKey(cardId: "base1-4", source: .tcgplayer, variant: .holo): MarketPrice(amountMinor: 25000, currency: "USD"),
            ]
        }, clock: { [t0] in t0 })

        guard case let .checked(hits) = try await checker.check() else { return XCTFail("prices were there") }

        XCTAssertEqual(asked.get(), [["sv03.5-025", "base1-4"]])
        XCTAssertEqual(hits.map(\.alert.uuid), ["up"])
        XCTAssertEqual(hits.first?.price, eur(1200))
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: store.alerts.get().map { ($0.uuid, $0.armed) }), ["up": false, "down": true, "us": true])
        XCTAssertEqual(store.updates.get(), 1)

        // Next day, same prices: nothing fires and nothing is written.
        let again = try await checker.check()
        XCTAssertEqual(again, AlertCheckResult.checked([]))
        XCTAssertEqual(store.updates.get(), 1)
    }

    func testCheckWithoutPricesChangesNothing() async throws {
        let store = FakeStore([alert()])
        let result = try await PriceAlertChecker(store: store, prices: { _ in nil }, clock: { [t0] in t0 }).check()
        XCTAssertEqual(result, AlertCheckResult.pricesUnavailable)
        XCTAssertTrue(store.alerts.get()[0].armed)
        XCTAssertEqual(store.updates.get(), 0)
    }

    func testCheckWithoutAlertsDoesNotAskForPrices() async throws {
        let asked = FxLocked(false)
        let result = try await PriceAlertChecker(store: FakeStore([]), prices: { _ in asked.set(true); return [:] }).check()
        XCTAssertEqual(result, AlertCheckResult.checked([]))
        XCTAssertFalse(asked.get())
    }

    // iOS (review d5a): a fired alert's notification is pending before the alert is disarmed, and stays pending until
    // the worker removes it.
    func testFiredHitsWaitInTheOutboxUntilDeliveredAndComeBackOnTheNextCheck() async throws {
        let store = FakeStore([alert(threshold: 1000, uuid: "up")])
        let outbox = InMemoryPendingAlertNotifications()
        let checker = PriceAlertChecker(store: store, prices: { _ in
            [PriceKey(cardId: "sv03.5-025", source: .cardmarket, variant: .normal): MarketPrice(amountMinor: 1200, currency: "EUR")]
        }, clock: { [t0] in t0 }, outbox: outbox)

        guard case let .checked(first) = try await checker.check() else { return XCTFail("prices were there") }
        XCTAssertEqual(first.map(\.alert.uuid), ["up"])
        let value1 = try await outbox.pending().map(\.alert.uuid)
        XCTAssertEqual(value1, ["up"], "written before the alert was disarmed")
        XCTAssertFalse(store.alerts.get()[0].armed)

        // Not delivered: the next check hands it out again although the alert no longer fires.
        guard case let .checked(second) = try await checker.check() else { return XCTFail("prices were there") }
        XCTAssertEqual(second.map(\.alert.uuid), ["up"])

        try await outbox.remove(uuids: ["up"])
        let value2 = try await checker.check()
        XCTAssertEqual(value2, AlertCheckResult.checked([]))
    }

    func testAFailedAlertUpdateLeavesTheHitPendingSoItIsNotLost() async throws {
        final class FailingStore: PriceAlertStore, @unchecked Sendable {
            struct Boom: Error {}
            let alerts: [PriceAlert]
            init(_ alerts: [PriceAlert]) { self.alerts = alerts }
            func observeAll() -> AsyncStream<[PriceAlert]> { AsyncStream { $0.finish() } }
            func all() async throws -> [PriceAlert] { alerts }
            func count() async throws -> Int { alerts.count }
            func save(_ alert: PriceAlert) async throws {}
            func update(_ alerts: [PriceAlert]) async throws { throw Boom() }
            func delete(uuid: String) async throws {}
        }
        let outbox = InMemoryPendingAlertNotifications()
        let checker = PriceAlertChecker(store: FailingStore([alert(threshold: 1000, uuid: "up")]), prices: { _ in
            [PriceKey(cardId: "sv03.5-025", source: .cardmarket, variant: .normal): MarketPrice(amountMinor: 1200, currency: "EUR")]
        }, clock: { [t0] in t0 }, outbox: outbox)

        do {
            _ = try await checker.check()
            XCTFail("the update failed")
        } catch {}
        let value3 = try await outbox.pending().map(\.alert.uuid)
        XCTAssertEqual(value3, ["up"])
    }

    func testMergeKeepsOneHitPerAlertAndTheFreshOneWins() {
        let old = PriceAlertHit(alert: alert(uuid: "a"), price: eur(100))
        let other = PriceAlertHit(alert: alert(uuid: "b"), price: eur(200))
        let fresh = PriceAlertHit(alert: alert(uuid: "a"), price: eur(300))
        XCTAssertEqual(PriceAlertChecker.merge([old, other], [fresh]), [other, fresh])
    }

    func testNewAlertsAreArmedAndNeedAPositiveThreshold() {
        let created = PriceAlert.new(cardId: "sv03.5-025", cardLanguage: "de", source: .cardmarket, variant: .normal, direction: .above,
                                     thresholdMinor: 1000, currency: "EUR", now: t0, uuid: "u-1")!
        XCTAssertTrue(created.armed)
        XCTAssertNil(created.triggeredAt)
        XCTAssertEqual(created.cardLanguage, "de")
        XCTAssertEqual(PriceAlert(created.entity), created)
        XCTAssertNil(PriceAlert.new(cardId: "x", cardLanguage: "en", source: .cardmarket, variant: .normal, direction: .below,
                                    thresholdMinor: 0, currency: "EUR", now: t0))
    }

    func testCurrentPricesComeFromCachedRowsWithAHeadline() {
        let rows = [
            CachedPriceEntity(cardId: "a", source: .cardmarket, variant: .normal, currency: "EUR", trend: 120, low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch),
            CachedPriceEntity(cardId: "a", source: .tcgplayer, variant: .normal, currency: "USD", trend: nil, low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch),
            CachedPriceEntity(cardId: "b", source: .cardmarket, variant: .normal, currency: "EUR", trend: 5, low: nil, avg: nil, priceDate: nil, fetchedAt: .epoch),
        ]
        XCTAssertEqual(MarketPrice.of(rows, cardIds: ["a"]), [PriceKey(cardId: "a", source: .cardmarket, variant: .normal): eur(120)])
    }

    // MARK: Schedule

    func testNextCheckIsTheNext7amInBerlinInWinterAndSummer() {
        // Winter (CET, UTC+1): 07:00 Berlin = 06:00Z.
        XCTAssertEqual(PriceAlertSchedule.secondsUntilNextCheck(fxInstant("2026-11-18T05:00:00Z")), 3600)
        XCTAssertEqual(PriceAlertSchedule.secondsUntilNextCheck(fxInstant("2026-11-18T07:00:00Z")), 23 * 3600)
        XCTAssertEqual(PriceAlertSchedule.secondsUntilNextCheck(fxInstant("2026-11-18T06:00:00Z")), 86_400, "exactly at the time means tomorrow")
        // Summer (CEST, UTC+2): 07:00 Berlin = 05:00Z.
        XCTAssertEqual(PriceAlertSchedule.secondsUntilNextCheck(fxInstant("2026-07-01T04:30:00Z")), 1800)
        XCTAssertEqual(PriceAlertSchedule.delayUntilNextCheck(fxInstant("2026-07-01T04:30:00Z")), .seconds(1800))
    }

    func testBerlinOffsetChangesOnTheLastSundays() {
        // 2026: CEST from 29 March 01:00Z to 25 October 01:00Z.
        XCTAssertEqual(PriceAlertSchedule.berlinOffsetSeconds(at: fxInstant("2026-03-29T00:59:59Z")), 3600)
        XCTAssertEqual(PriceAlertSchedule.berlinOffsetSeconds(at: fxInstant("2026-03-29T01:00:00Z")), 7200)
        XCTAssertEqual(PriceAlertSchedule.berlinOffsetSeconds(at: fxInstant("2026-10-25T00:59:59Z")), 7200)
        XCTAssertEqual(PriceAlertSchedule.berlinOffsetSeconds(at: fxInstant("2026-10-25T01:00:00Z")), 3600)
        // The night of the change: from Saturday 08:00 Berlin (CET) to Sunday 07:00 (CEST) is 22 hours.
        XCTAssertEqual(PriceAlertSchedule.secondsUntilNextCheck(fxInstant("2026-03-28T07:00:00Z")), 22 * 3600)
    }
}
