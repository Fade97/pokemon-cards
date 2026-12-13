// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The daily 07:00 Europe/Berlin slots around `PriceAlertSchedule` (ADR 0013): the import runs at 05:30 Berlin, the
/// check from 07:00. Android's WorkManager runs a periodic job from the next slot on; iOS has no periodic job, only a
/// `BGAppRefreshTask` the system starts when it likes after `earliestBeginDate`, so the app also checks on foreground
/// when the last slot has passed without a check (`isDue`).
enum PriceAlertSlots {
    /// The next 07:00 Berlin after `now`, always later than `now`; DST-correct (`PriceAlertSchedule`).
    static func next(after now: Instant) -> Instant {
        now.plus(seconds: PriceAlertSchedule.secondsUntilNextCheck(now))
    }

    /// The latest 07:00 Berlin at or before `now`: one calendar day before `next(after:)`, which is 23, 24 or 25 hours
    /// earlier on the two days of the year the clocks change. 07:00 Berlin is 05:00 or 06:00 UTC, far from the
    /// changeover at 01:00 UTC, so the offset one day earlier is the offset of the slot itself.
    static func previous(atOrBefore now: Instant) -> Instant {
        let next = next(after: now)
        let dayBefore = next.minus(seconds: 86_400)
        let offsetNext = Int64(PriceAlertSchedule.berlinOffsetSeconds(at: next))
        let offsetPrevious = Int64(PriceAlertSchedule.berlinOffsetSeconds(at: dayBefore))
        return dayBefore.plus(seconds: offsetNext - offsetPrevious)
    }

    /// Whether a check is due: none yet, or the last one is from before the latest slot.
    static func isDue(lastCheck: Instant?, now: Instant) -> Bool {
        guard let lastCheck else { return true }
        return lastCheck < previous(atOrBefore: now)
    }
}

/// The exponential backoff after a check that could not fetch prices: WorkManager's `BackoffPolicy.EXPONENTIAL` from
/// 15 minutes, with `maxAttempts` tries (Android `PriceAlertWorker.MAX_ATTEMPTS`) before the next slot takes over.
enum PriceAlertBackoff {
    static let initialSeconds: Int64 = 15 * 60
    static let maxAttempts = 4

    /// The wait after `attempts` failed runs in a row (1 → 15 min, 2 → 30 min, …).
    static func delaySeconds(afterAttempts attempts: Int) -> Int64 {
        guard attempts > 0 else { return 0 }
        return initialSeconds << Int64(min(attempts - 1, 10))
    }
}
