// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import Foilark

final class FrameThrottleTests: XCTestCase {
    private struct FakeClock {
        var milliseconds: UInt64 = 10_000
        mutating func advance(by delta: UInt64) { milliseconds += delta }
    }

    func testCPUStartsAtMostFourFramesPerSecond() {
        var clock = FakeClock()
        var throttle = FrameThrottle(analysisMode: .cpu)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        clock.advance(by: 249)
        XCTAssertFalse(throttle.begin(at: clock.milliseconds))
        clock.advance(by: 1)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
    }

    func testGPUDropsFramesWhileBusyAndTakesNextAvailableFrame() {
        var clock = FakeClock()
        var throttle = FrameThrottle()
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        clock.advance(by: 15)
        XCTAssertFalse(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
    }

    func testBusyDropsDoNotMoveTheCPURateWindow() {
        var clock = FakeClock()
        var throttle = FrameThrottle(analysisMode: .cpu)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        clock.advance(by: 300)
        XCTAssertFalse(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
    }

    func testThermalStateReducesRateAndRecovers() {
        var clock = FakeClock()
        var throttle = FrameThrottle(analysisMode: .cpu, thermalState: .serious)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        clock.advance(by: 499)
        XCTAssertFalse(throttle.begin(at: clock.milliseconds))
        clock.advance(by: 1)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        throttle.thermalState = .critical
        clock.advance(by: 999)
        XCTAssertFalse(throttle.begin(at: clock.milliseconds))
        clock.advance(by: 1)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        throttle.thermalState = .fair
        clock.advance(by: 250)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
    }

    func testResumeClearsIntervalWhileKeepingInFlightExclusion() {
        let clock = FakeClock()
        var throttle = FrameThrottle(analysisMode: .cpu)
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
        throttle.resetInterval()
        XCTAssertFalse(throttle.begin(at: clock.milliseconds))
        throttle.finish()
        XCTAssertTrue(throttle.begin(at: clock.milliseconds))
    }
}
