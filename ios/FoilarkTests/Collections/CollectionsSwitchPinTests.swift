// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

@testable import Foilark

/// The view switch's pinning (review d5b): a list that settles with the header's edge right at the top must not flip
/// the flag on every layout pass (that kept the iPad's main thread busy under the accessibility audit).
@MainActor
final class CollectionsSwitchPinTests: XCTestCase {
    func testPinsAtTheTopAndUnpinsOnlyPastTheHysteresis() {
        XCTAssertFalse(CollectionsSwitchPin.next(pinned: false, blockMaxY: 0.5))
        XCTAssertTrue(CollectionsSwitchPin.next(pinned: false, blockMaxY: 0))
        XCTAssertTrue(CollectionsSwitchPin.next(pinned: false, blockMaxY: -300))
        // Jitter around the edge keeps it pinned.
        XCTAssertTrue(CollectionsSwitchPin.next(pinned: true, blockMaxY: 0.5))
        XCTAssertTrue(CollectionsSwitchPin.next(pinned: true, blockMaxY: CollectionsSwitchPin.hysteresis))
        XCTAssertFalse(CollectionsSwitchPin.next(pinned: true, blockMaxY: CollectionsSwitchPin.hysteresis + 1))
    }

    func testAFlickerOfLayoutPassesSettles() {
        // Estimates of a lazy list moving the edge by a few points each pass: one change, then none.
        var pinned = false
        var flips = 0
        for maxY in [-0.5, 0.4, -0.2, 3, -1, 6, 0.1] as [CGFloat] {
            let next = CollectionsSwitchPin.next(pinned: pinned, blockMaxY: maxY)
            if next != pinned { flips += 1 }
            pinned = next
        }
        XCTAssertEqual(flips, 1)
    }
}
