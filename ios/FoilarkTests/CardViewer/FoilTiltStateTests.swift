// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import XCTest

@testable import Foilark

/// When the viewer's sensor runs and what its samples do (Android `rememberFoilTilt`, ADR 0015).
@MainActor
final class FoilTiltStateTests: XCTestCase {
    @MainActor
    private final class FakeRotationSource: RotationRateSource {
        var handler: (@MainActor @Sendable (Double, Double, TimeInterval) -> Void)?
        var starts = 0
        var stops = 0

        func start(_ handler: @escaping @MainActor @Sendable (Double, Double, TimeInterval) -> Void) {
            starts += 1
            self.handler = handler
        }

        func stop() {
            stops += 1
            handler = nil
        }

        func emit(_ rateX: Double, _ rateY: Double, at timestamp: TimeInterval) {
            handler?(rateX, rateY, timestamp)
        }
    }

    func testTheSensorRunsOnlyWithFoilMotionAndTheViewerActive() {
        let source = FakeRotationSource()
        let state = FoilTiltState(source: source)

        state.configure(foil: false, motionAllowed: true, active: true)
        XCTAssertEqual(source.starts, 0)
        state.configure(foil: true, motionAllowed: false, active: true)
        XCTAssertEqual(source.starts, 0)
        state.configure(foil: true, motionAllowed: true, active: false)
        XCTAssertEqual(source.starts, 0)

        state.configure(foil: true, motionAllowed: true, active: true)
        XCTAssertEqual(source.starts, 1)
        XCTAssertTrue(state.running)
        XCTAssertFalse(state.touchControlled)
        // Configuring again does not register twice.
        state.configure(foil: true, motionAllowed: true, active: true)
        XCTAssertEqual(source.starts, 1)
    }

    func testSamplesIntegrateTheRotationRate() {
        let source = FakeRotationSource()
        let state = FoilTiltState(source: source)
        state.configure(foil: true, motionAllowed: true, active: true)

        // The first sample only sets the clock.
        source.emit(0, 2.5, at: 10)
        XCTAssertEqual(state.tilt, .rest)
        source.emit(0, 2.5, at: 10.05)
        XCTAssertEqual(state.tilt.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(state.tilt.y, 0, accuracy: 0.0001)
    }

    func testATurnedInterfaceMapsTheAxes() {
        let source = FakeRotationSource()
        let state = FoilTiltState(source: source)
        state.quarterTurns = 1
        state.configure(foil: true, motionAllowed: true, active: true)
        source.emit(2.5, 0, at: 1)
        source.emit(2.5, 0, at: 1.05)
        XCTAssertEqual(state.tilt.x, 0.25, accuracy: 0.0001)
    }

    func testLeavingTheForegroundStopsTheSensorAndTheLightReturnsToRest() {
        let source = FakeRotationSource()
        let state = FoilTiltState(source: source)
        state.configure(foil: true, motionAllowed: true, active: true)
        source.emit(0, 2.5, at: 1)
        source.emit(0, 2.5, at: 1.05)
        XCTAssertNotEqual(state.tilt, .rest)

        state.configure(foil: true, motionAllowed: true, active: false)
        XCTAssertEqual(source.stops, 1)
        XCTAssertFalse(state.running)
        XCTAssertEqual(state.tilt, .rest)

        // Back in the foreground: the clock starts afresh, so the pause is no jump.
        state.configure(foil: true, motionAllowed: true, active: true)
        source.emit(0, 2.5, at: 100)
        XCTAssertEqual(state.tilt, .rest)
    }

    func testTurningReduceMotionOnWhileOpenStopsTheLight() {
        let source = FakeRotationSource()
        let state = FoilTiltState(source: source)
        state.configure(foil: true, motionAllowed: true, active: true)
        source.emit(1, 1, at: 1)
        source.emit(1, 1, at: 1.05)

        state.configure(foil: true, motionAllowed: false, active: true)
        XCTAssertEqual(source.stops, 1)
        XCTAssertEqual(state.tilt, .rest)
        // A late sample after the stop changes nothing.
        state.sample(rateX: 5, rateY: 5, timestamp: 2)
        XCTAssertEqual(state.tilt, .rest)
    }

    func testWithoutAGyroscopeTheFingerMovesTheLight() {
        let state = FoilTiltState(source: nil)
        state.configure(foil: true, motionAllowed: true, active: true)
        XCTAssertTrue(state.touchControlled)
        XCTAssertFalse(state.running)

        // A finger holding the light keeps it while the viewer reconfigures.
        state.touching = true
        state.tilt = Tilt(x: 0.5, y: 0.5)
        state.configure(foil: true, motionAllowed: true, active: true)
        XCTAssertEqual(state.tilt, Tilt(x: 0.5, y: 0.5))

        // Reduce Motion: no touch control either, and the light is at rest.
        state.configure(foil: true, motionAllowed: false, active: true)
        XCTAssertFalse(state.touchControlled)
        XCTAssertFalse(state.touching)
        XCTAssertEqual(state.tilt, .rest)
    }

    func testAFixedTiltNeverMoves() {
        let state = FoilTiltState(fixed: Tilt(x: 0.6, y: -0.2))
        state.configure(foil: true, motionAllowed: true, active: true)
        state.configure(foil: true, motionAllowed: false, active: false)
        XCTAssertEqual(state.tilt, Tilt(x: 0.6, y: -0.2))
        XCTAssertFalse(state.touchControlled)
    }
}
