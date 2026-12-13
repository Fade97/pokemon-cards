// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMotion
import Foundation
import Observation
import UIKit

/// Rotation rates of the device (rad/s around its x and y axes) with their timestamps in seconds. The real one is
/// CoreMotion; tests drive a fake.
@MainActor
protocol RotationRateSource: AnyObject {
    func start(_ handler: @escaping @MainActor @Sendable (_ rateX: Double, _ rateY: Double, _ timestamp: TimeInterval) -> Void)
    func stop()
}

/// CoreMotion's bias-corrected rotation rate (device motion), or the raw gyroscope where device motion is missing.
/// Android uses `TYPE_GYROSCOPE`, which is calibrated as well.
@MainActor
final class CoreMotionRotationSource: RotationRateSource {
    /// Apple asks for one motion manager per app.
    private static let manager = CMMotionManager()

    /// About 120 Hz, so the light keeps up with a 60 or 120 Hz screen (Android `GyroSamplingMicros`).
    private static let interval: TimeInterval = 1.0 / 120

    /// The source, or nil without a gyroscope (the simulator, some old iPads): then the light follows a held finger.
    static func makeIfAvailable() -> CoreMotionRotationSource? {
        manager.isDeviceMotionAvailable || manager.isGyroAvailable ? CoreMotionRotationSource() : nil
    }

    func start(_ handler: @escaping @MainActor @Sendable (Double, Double, TimeInterval) -> Void) {
        let manager = Self.manager
        if manager.isDeviceMotionAvailable {
            manager.deviceMotionUpdateInterval = Self.interval
            manager.startDeviceMotionUpdates(to: .main) { motion, _ in
                guard let motion else { return }
                let rate = motion.rotationRate
                let timestamp = motion.timestamp
                MainActor.assumeIsolated { handler(rate.x, rate.y, timestamp) }
            }
        } else if manager.isGyroAvailable {
            manager.gyroUpdateInterval = Self.interval
            manager.startGyroUpdates(to: .main) { gyro, _ in
                guard let gyro else { return }
                let rate = gyro.rotationRate
                let timestamp = gyro.timestamp
                MainActor.assumeIsolated { handler(rate.x, rate.y, timestamp) }
            }
        }
    }

    func stop() {
        Self.manager.stopDeviceMotionUpdates()
        Self.manager.stopGyroUpdates()
    }
}

/// The tilt that drives the viewer's foil light (#167, Android `FoilTiltState` and `rememberFoilTilt`): from the
/// gyroscope when the device has one, otherwise from a finger held on the card (`touchControlled`).
///
/// The sensor runs only while the viewer is open, a page has foil, motion is allowed and the app is active: it stops
/// when the viewer closes or the app leaves the foreground, and the light returns to rest.
@MainActor
@Observable
final class FoilTiltState {
    var tilt: Tilt = .rest

    /// No gyroscope, and motion allowed: touch and hold the card, then drag, to move the light.
    private(set) var touchControlled = false

    /// A finger is moving the light (touch fallback): the viewer's own drag leaves the gesture alone.
    var touching = false

    /// How far the interface is turned (Android's display rotation), so a turned device maps its axes to the screen.
    @ObservationIgnored var quarterTurns = 0

    private let source: RotationRateSource?
    private let fixed: Bool
    @ObservationIgnored private var lastTimestamp: TimeInterval?
    @ObservationIgnored private(set) var running = false

    /// The live tilt over `source` (CoreMotion by default; nil means no gyroscope).
    init(source: RotationRateSource? = CoreMotionRotationSource.makeIfAvailable()) {
        self.source = source
        fixed = false
    }

    /// A tilt that never moves, for screenshots and previews.
    init(fixed tilt: Tilt) {
        source = nil
        fixed = true
        self.tilt = tilt
    }

    /// Starts or stops the sensor. `foil`: a page of the viewer has a light; `motionAllowed`: see
    /// `FoilLight.motionAllowed`; `active`: the viewer is on screen and the app in the foreground.
    func configure(foil: Bool, motionAllowed: Bool, active: Bool) {
        guard !fixed else { return }
        let enabled = foil && motionAllowed
        touchControlled = enabled && source == nil
        let shouldRun = enabled && active && source != nil
        if shouldRun, !running {
            running = true
            lastTimestamp = nil
            source?.start { [weak self] rateX, rateY, timestamp in
                self?.sample(rateX: rateX, rateY: rateY, timestamp: timestamp)
            }
        } else if !shouldRun, running {
            running = false
            source?.stop()
        }
        // Back to rest, unless a finger is moving the light right now (the touch fallback has no sensor to run).
        let heldByFinger = touchControlled && touching && active
        if !shouldRun, !heldByFinger {
            touching = false
            tilt = .rest
        }
    }

    /// One sensor sample; the first after a start only sets the clock.
    func sample(rateX: Double, rateY: Double, timestamp: TimeInterval) {
        guard running else { return }
        defer { lastTimestamp = timestamp }
        guard let last = lastTimestamp else { return }
        tilt = FoilLight.step(tilt, rateX: rateX, rateY: rateY, quarterTurns: quarterTurns, dtSeconds: timestamp - last)
    }

    /// Android's `Surface.ROTATION_0…270` for an interface orientation: 1 is landscape with the top of the device to
    /// the left (`.landscapeRight`, home button on the right), 3 the other way round.
    nonisolated static func quarterTurns(_ orientation: UIInterfaceOrientation) -> Int {
        switch orientation {
        case .landscapeRight: 1
        case .portraitUpsideDown: 2
        case .landscapeLeft: 3
        default: 0
        }
    }
}
