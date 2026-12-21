// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import os

/// When the last alert check finished and how often it failed in a row. iOS only: WorkManager keeps this for Android.
protocol PriceAlertCheckState: Sendable {
    var lastCheck: Instant? { get }
    var failedAttempts: Int { get }
    func recordCheck(at: Instant)
    func recordFailedAttempt()
    func resetAttempts()
}

/// `UserDefaults`-backed `PriceAlertCheckState`.
final class UserDefaultsPriceAlertCheckState: PriceAlertCheckState, @unchecked Sendable {
    static let lastCheckKey = "price_alert_last_check"
    static let attemptsKey = "price_alert_failed_attempts"

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var lastCheck: Instant? {
        lock.lock()
        defer { lock.unlock() }
        return (defaults.object(forKey: Self.lastCheckKey) as? NSNumber).map { Instant(epochMilliseconds: $0.int64Value) }
    }

    var failedAttempts: Int {
        lock.lock()
        defer { lock.unlock() }
        return defaults.integer(forKey: Self.attemptsKey)
    }

    func recordCheck(at instant: Instant) {
        lock.lock()
        defaults.set(NSNumber(value: instant.epochMilliseconds), forKey: Self.lastCheckKey)
        defaults.set(0, forKey: Self.attemptsKey)
        lock.unlock()
    }

    func recordFailedAttempt() {
        lock.lock()
        defaults.set(defaults.integer(forKey: Self.attemptsKey) + 1, forKey: Self.attemptsKey)
        lock.unlock()
    }

    func resetAttempts() {
        lock.lock()
        defaults.set(0, forKey: Self.attemptsKey)
        lock.unlock()
    }
}

/// What one run of the check did.
enum PriceAlertRunOutcome: Sendable, Hashable {
    enum Skip: Sendable, Hashable {
        /// Not Pro: nothing happens and the alerts stay (ADR 0013), so they work again when Pro comes back.
        case notPro
        /// Notifications are off: a check would disarm alerts that nobody saw, so the alerts stay armed.
        case notificationsOff
        /// The last slot's check is done already (`runIfDue` only).
        case notDue
    }

    case skipped(Skip)
    /// Every alert was evaluated; `notified` fired and got a notification.
    case checked(notified: Int)
    /// The prices could not be fetched; try again in `afterSeconds` (15 minutes, doubling, four tries).
    case retry(afterSeconds: Int64)
    /// Out of tries or the alerts could not be read; the next slot takes over.
    case failed

    /// The task's success for `BGTask.setTaskCompleted`.
    var succeeded: Bool {
        switch self {
        case .skipped, .checked: return true
        case .retry, .failed: return false
        }
    }
}

/// The daily price-alert check on the phone (#76, ADR 0013): android `PriceAlertWorker.doWork`. Only the system parts
/// differ; the rules and the check are FoilarkCore's `PriceAlertChecker`. Runs from the background task and when the
/// app comes to the foreground with a slot's check missing; runs never overlap.
final class PriceAlertWorker: Sendable {
    private let entitlements: any Entitlements
    private let notifier: any AlertNotifying
    private let checker: PriceAlertChecker
    private let state: any PriceAlertCheckState
    private let clock: @Sendable () -> Instant
    private let outbox: (any PendingAlertNotificationStore)?
    private let lock = AsyncLock()
    private static let log = Logger(subsystem: "de.fabianduerkop.foilark", category: "PriceAlerts")

    init(
        entitlements: any Entitlements, notifier: any AlertNotifying, checker: PriceAlertChecker, state: any PriceAlertCheckState,
        clock: @escaping @Sendable () -> Instant = { Instant.now() }, outbox: (any PendingAlertNotificationStore)? = nil
    ) {
        self.outbox = outbox
        self.entitlements = entitlements
        self.notifier = notifier
        self.checker = checker
        self.state = state
        self.clock = clock
    }

    /// A check now, whether or not one is due: the background task's and the debug button's (`runNow`).
    func run() async -> PriceAlertRunOutcome { await serialized(onlyIfDue: false) }

    /// A check when the latest 07:00 Berlin slot has passed without one: on app foreground.
    func runIfDue() async -> PriceAlertRunOutcome { await serialized(onlyIfDue: true) }

    private func serialized(onlyIfDue: Bool) async -> PriceAlertRunOutcome {
        do {
            return try await lock.withLock { await self.check(onlyIfDue: onlyIfDue) }
        } catch {
            return .failed
        }
    }

    private func check(onlyIfDue: Bool) async -> PriceAlertRunOutcome {
        // Without Pro it does nothing and keeps the alerts, so they work again when Pro comes back.
        guard await entitlements.isProNow() else { return .skipped(.notPro) }
        // Without the notification permission a check would disarm alerts that nobody saw; keep them armed until the
        // user allows notifications again.
        guard await notifier.permitted() else { return .skipped(.notificationsOff) }
        let now = clock()
        if onlyIfDue, !PriceAlertSlots.isDue(lastCheck: state.lastCheck, now: now) {
            // Not a check's time, but notifications an earlier run couldn't hand over go out now.
            await deliverPending()
            return .skipped(.notDue)
        }
        do {
            switch try await checker.check() {
            case .pricesUnavailable:
                state.recordFailedAttempt()
                let attempts = state.failedAttempts
                if attempts < PriceAlertBackoff.maxAttempts { return .retry(afterSeconds: PriceAlertBackoff.delaySeconds(afterAttempts: attempts)) }
                state.resetAttempts()
                return .failed
            case .checked(let hits):
                state.recordCheck(at: now)
                return .checked(notified: await deliver(hits))
            }
        } catch {
            Self.log.error("Alert check failed: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// Hands `hits` to the notifier and clears the accepted ones from the outbox; how many were accepted.
    private func deliver(_ hits: [PriceAlertHit]) async -> Int {
        if hits.isEmpty { return 0 }
        let delivered = await notifier.deliver(hits)
        do {
            try await outbox?.remove(uuids: delivered)
        } catch {
            Self.log.error("Could not clear delivered alerts: \(String(describing: error), privacy: .public)")
        }
        return delivered.count
    }

    private func deliverPending() async {
        guard let outbox, let waiting = try? await outbox.pending(), !waiting.isEmpty else { return }
        _ = await deliver(waiting)
    }
}
