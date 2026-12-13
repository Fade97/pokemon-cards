// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The 07:00 Europe/Berlin slots (ADR 0013) around core's `PriceAlertSchedule`: the BGTask's earliest date, the
/// foreground "is a check due" rule and the retry backoff. Core's own tests cover `secondsUntilNextCheck`; these are the
/// parts iOS adds, with the two clock changes of the year.
final class PriceAlertSlotsTests: XCTestCase {
    private func at(_ text: String) -> Instant { instant(text) }

    // MARK: Next slot

    func testTheNextSlotIsSevenBerlinTimeInWinterAndSummer() {
        // Winter: CET = UTC+1, so 07:00 is 06:00Z.
        XCTAssertEqual(PriceAlertSlots.next(after: at("2026-11-18T05:00:00Z")), at("2026-11-18T06:00:00Z"))
        // Summer: CEST = UTC+2, so 07:00 is 05:00Z.
        XCTAssertEqual(PriceAlertSlots.next(after: at("2026-07-01T04:00:00Z")), at("2026-07-01T05:00:00Z"))
    }

    func testAtTheSlotItselfTheNextOneIsTomorrow() {
        XCTAssertEqual(PriceAlertSlots.next(after: at("2026-11-18T06:00:00Z")), at("2026-11-19T06:00:00Z"))
    }

    func testTheNextSlotAcrossTheSpringChangeIs23HoursAfterTheLastWinterOne() {
        // Berlin changes at 2026-03-29T01:00Z.
        let saturday = at("2026-03-28T06:00:00Z") // 07:00 CET
        let sunday = PriceAlertSlots.next(after: saturday)
        XCTAssertEqual(sunday, at("2026-03-29T05:00:00Z"), "07:00 CEST")
        XCTAssertEqual(sunday.epochMilliseconds - saturday.epochMilliseconds, 23 * 3_600_000)
        XCTAssertEqual(PriceAlertSlots.next(after: sunday), at("2026-03-30T05:00:00Z"))
    }

    func testTheNextSlotAcrossTheAutumnChangeIs25HoursAfterTheLastSummerOne() {
        // Berlin changes at 2026-10-25T01:00Z.
        let saturday = at("2026-10-24T05:00:00Z") // 07:00 CEST
        let sunday = PriceAlertSlots.next(after: saturday)
        XCTAssertEqual(sunday, at("2026-10-25T06:00:00Z"), "07:00 CET")
        XCTAssertEqual(sunday.epochMilliseconds - saturday.epochMilliseconds, 25 * 3_600_000)
    }

    // MARK: Previous slot

    func testThePreviousSlotIsTheLatestOneAtOrBeforeNow() {
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-11-18T10:00:00Z")), at("2026-11-18T06:00:00Z"))
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-11-18T06:00:00Z")), at("2026-11-18T06:00:00Z"), "the slot itself counts")
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-11-18T05:59:59Z")), at("2026-11-17T06:00:00Z"))
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-07-01T04:59:00Z")), at("2026-06-30T05:00:00Z"))
    }

    func testThePreviousSlotAcrossTheSpringChange() {
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-03-29T04:00:00Z")), at("2026-03-28T06:00:00Z"), "before 07:00 CEST on the Sunday")
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-03-29T10:00:00Z")), at("2026-03-29T05:00:00Z"))
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-03-30T04:00:00Z")), at("2026-03-29T05:00:00Z"))
    }

    func testThePreviousSlotAcrossTheAutumnChange() {
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-10-25T05:30:00Z")), at("2026-10-24T05:00:00Z"), "before 07:00 CET on the Sunday")
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-10-25T07:00:00Z")), at("2026-10-25T06:00:00Z"))
        XCTAssertEqual(PriceAlertSlots.previous(atOrBefore: at("2026-10-26T05:30:00Z")), at("2026-10-25T06:00:00Z"))
    }

    func testPreviousAndNextAreOneDayApartAroundTheYear() {
        // Every hour of a leap-free year: next is after now, previous at or before it, a day (23–25 h) between them.
        var now = at("2026-01-01T00:00:00Z")
        let end = at("2027-01-01T00:00:00Z")
        while now < end {
            let next = PriceAlertSlots.next(after: now)
            let previous = PriceAlertSlots.previous(atOrBefore: now)
            XCTAssertGreaterThan(next, now, "\(now)")
            XCTAssertLessThanOrEqual(previous, now, "\(now)")
            let hours = (next.epochMilliseconds - previous.epochMilliseconds) / 3_600_000
            XCTAssertTrue((23...25).contains(hours), "\(now): \(hours) h")
            now = now.plus(hours: 1)
        }
    }

    // MARK: Is a check due

    func testNoCheckYetIsDue() {
        XCTAssertTrue(PriceAlertSlots.isDue(lastCheck: nil, now: at("2026-11-18T10:00:00Z")))
    }

    func testACheckSinceTheLastSlotIsNotDueAgain() {
        let now = at("2026-11-18T10:00:00Z")
        XCTAssertFalse(PriceAlertSlots.isDue(lastCheck: at("2026-11-18T06:05:00Z"), now: now))
        XCTAssertFalse(PriceAlertSlots.isDue(lastCheck: at("2026-11-18T06:00:00Z"), now: now), "at the slot counts")
        XCTAssertFalse(PriceAlertSlots.isDue(lastCheck: at("2026-11-18T09:59:00Z"), now: now))
    }

    func testACheckFromBeforeTheLastSlotIsDue() {
        let now = at("2026-11-18T10:00:00Z")
        XCTAssertTrue(PriceAlertSlots.isDue(lastCheck: at("2026-11-18T05:59:00Z"), now: now), "before the import settled")
        XCTAssertTrue(PriceAlertSlots.isDue(lastCheck: at("2026-11-17T20:00:00Z"), now: now))
    }

    func testBeforeTodaysSlotYesterdaysCheckIsStillEnough() {
        // 06:30 Berlin: today's import is done but the check slot (07:00) hasn't come.
        let now = at("2026-11-18T05:30:00Z")
        XCTAssertFalse(PriceAlertSlots.isDue(lastCheck: at("2026-11-17T08:00:00Z"), now: now))
        XCTAssertTrue(PriceAlertSlots.isDue(lastCheck: at("2026-11-16T08:00:00Z"), now: now))
    }

    // MARK: Backoff

    func testTheBackoffDoublesFromFifteenMinutes() {
        XCTAssertEqual(PriceAlertBackoff.delaySeconds(afterAttempts: 0), 0)
        XCTAssertEqual((1...4).map(PriceAlertBackoff.delaySeconds(afterAttempts:)), [900, 1800, 3600, 7200])
        XCTAssertEqual(PriceAlertBackoff.maxAttempts, 4, "Android's MAX_ATTEMPTS")
    }
}
