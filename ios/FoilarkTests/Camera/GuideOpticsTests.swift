// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import Foilark

/// Android GuideOpticsTest uses the S25 Ultra's 6.3 mm lens, 9.792 mm sensor width and 100 mm closest focus.
final class GuideOpticsTests: XCTestCase {
    private let sensorToFocalRatio = 9.792 / 6.3

    func testAtOneTimesAFilledGuideIsCloserThanTheS25CanFocus() {
        let distance = 88 / (0.78 * sensorToFocalRatio)
        XCTAssertEqual(distance, 72.6, accuracy: 0.5)
        XCTAssertLessThan(distance, 100)
    }

    func testZoomMovesTheGuideBeyondClosestFocusWithMargin() {
        let factor = zoom(closest: 100)
        XCTAssertEqual(factor, 1.79, accuracy: 0.01)
        XCTAssertEqual(88 * factor / (0.78 * sensorToFocalRatio), 130, accuracy: 0.5)
    }

    func testLensThatFocusesCloseEnoughStaysAtOneTimes() {
        XCTAssertEqual(zoom(closest: 50), 1)
    }

    func testFixedFocusOrUnknownOpticsStayAtOneTimes() {
        XCTAssertEqual(zoom(closest: 0), 1)
        XCTAssertEqual(zoom(closest: -1), 1)
        XCTAssertEqual(GuideOptics.zoom(sensorToFocalRatio: 0, closestFocusMM: 100, deviceMaxZoom: 10), 1)
    }

    func testZoomStaysBelowTelephotoThresholdAndWithinCameraLimits() {
        XCTAssertEqual(zoom(closest: 250), 1.9)
        XCTAssertEqual(zoom(closest: 250, maximum: 1.5), 1.5)
        XCTAssertEqual(zoom(closest: 100, maximum: 1), 1)
    }

    private func zoom(closest: Double, maximum: Double = 10) -> Double {
        GuideOptics.zoom(sensorToFocalRatio: sensorToFocalRatio, closestFocusMM: closest, deviceMaxZoom: maximum)
    }
}
