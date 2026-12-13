// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import FoilarkCore

/// Which simulated light the card viewer draws over a card (ADR 0015, #167; Android `FoilFinish` in `FoilLight.kt`). It
/// follows the finish the user recorded on their own copy, never anything the app detected, and it is the same generic
/// light for every card: it decorates, it does not describe where a card's foil sits.
enum FoilFinish: Sendable, Hashable, CaseIterable {
    /// A broad, coloured band: holo cards catch the light in a wide sweep.
    case holo
    /// A narrower, paler band.
    case reverseHolo

    /// Width of the light band as a fraction of the card's diagonal.
    var bandWidth: CGFloat {
        switch self {
        case .holo: 0.55
        case .reverseHolo: 0.32
        }
    }

    /// Strength of the light with the phone at rest.
    var restAlpha: CGFloat {
        switch self {
        case .holo: 0.3
        case .reverseHolo: 0.18
        }
    }

    /// Strength at full tilt.
    var peakAlpha: CGFloat {
        switch self {
        case .holo: 0.75
        case .reverseHolo: 0.5
        }
    }

    /// The light for a print the user owns in `finishes`: Holo wins over Reverse Holo; Normal and Other get none.
    static func of<S: Sequence>(_ finishes: S) -> FoilFinish? where S.Element == Finish {
        let owned = Set(finishes)
        if owned.contains(.holo) { return .holo }
        if owned.contains(.reverseHolo) { return .reverseHolo }
        return nil
    }

    /// The light over the official art of the print `cardId` in `language` (Android `officialFoil`): only when the
    /// user owns that print (same card, same language) as Holo or Reverse Holo. Copies in other languages are other
    /// prints with their own art. Own photos never get a light.
    static func official(cardId: String, language: String, copies: [CopyWithCard]) -> FoilFinish? {
        of(copies.filter { $0.card.id == cardId && $0.card.language == language }.map(\.copy.finish))
    }
}

/// How far the phone (or the finger, without a gyroscope) is tilted, per screen axis, from -1 to 1; 0 is at rest.
/// `x` > 0: the right edge tilted away from the viewer. `y` > 0: the top edge tilted towards them. On screen both move
/// the light right and down.
struct Tilt: Sendable, Hashable {
    var x: CGFloat
    var y: CGFloat

    static let rest = Tilt(x: 0, y: 0)

    /// 0 at rest, 1 at full tilt on either axis or beyond.
    var amount: CGFloat { min(1, hypot(x, y)) }
}

/// The two points a linear gradient runs between, in points of the card.
struct GradientLine: Sendable, Hashable {
    var start: CGPoint
    var end: CGPoint
}

/// The tilt light's math (ADR 0015, Android `FoilLight`), free of SwiftUI state and CoreMotion so it can be tested.
///
/// The tilt is the gyroscope's rotation rate integrated over time and eased back to rest: it follows movement and
/// settles wherever the phone is held, so there is no baseline to reset when the grip changes, and gyro drift fades out
/// instead of adding up.
enum FoilLight {
    /// A turn of this many radians (about 29°) is full tilt.
    static let maxTiltRadians: CGFloat = 0.5

    /// Time constant of the ease back to rest: after this long a held tilt has faded to ~37 %.
    static let settleSeconds: CGFloat = 1.2

    /// A longer gap between gyroscope samples (the app was paused) counts as this long, so the light never jumps.
    static let maxStepSeconds: CGFloat = 0.1

    /// How far one unit of tilt moves the band along the card's diagonal; full tilt on one axis sweeps it off the card.
    private static let bandSweep: CGFloat = 0.6

    /// How far one unit of tilt moves the glare, against the band: the two layers move apart (the slight parallax).
    private static let glareSweep: CGFloat = -0.35

    /// Radius of the glare as a fraction of the card's width.
    static let glareRadius: CGFloat = 0.6

    /// Advances `tilt` by one gyroscope sample: `rateX` and `rateY` are the rotation rates (rad/s) around the device's
    /// x axis (to the right in portrait) and y axis (to the top), as CoreMotion's `rotationRate` reports them, and
    /// `quarterTurns` is how far the interface is turned (see `quarterTurns(for:)`).
    static func step(_ tilt: Tilt, rateX: CGFloat, rateY: CGFloat, quarterTurns: Int, dtSeconds: CGFloat) -> Tilt {
        let dt = min(max(dtSeconds, 0), maxStepSeconds)
        // Rotation rates around the screen's right and up axes. Turned 90° (top to the left), screen right is the
        // device's -y and screen up its +x; the other turns follow.
        let aboutRight: CGFloat
        let aboutUp: CGFloat
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: (aboutRight, aboutUp) = (-rateY, rateX)
        case 2: (aboutRight, aboutUp) = (-rateX, -rateY)
        case 3: (aboutRight, aboutUp) = (rateY, -rateX)
        default: (aboutRight, aboutUp) = (rateX, rateY)
        }
        let decay = exp(-dt / settleSeconds)
        // Around the up axis (positive turns the right edge away) moves the light sideways; around the right axis
        // (positive turns the top edge towards the viewer) moves it up and down.
        return Tilt(
            x: clampUnit(tilt.x * decay + aboutUp * dt / maxTiltRadians),
            y: clampUnit(tilt.y * decay + aboutRight * dt / maxTiltRadians)
        )
    }

    /// The touch fallback: a finger at `position` on a card of `size` tilts it towards that point; the centre is rest.
    static func fromTouch(_ position: CGPoint, size: CGSize) -> Tilt {
        guard size.width > 0, size.height > 0 else { return .rest }
        return Tilt(x: clampUnit(position.x / size.width * 2 - 1), y: clampUnit(position.y / size.height * 2 - 1))
    }

    /// Where the light band lies on a card of `size`: a gradient across the diagonal from top left to bottom right,
    /// `bandWidth` wide, centred mid-card at rest and pushed along the diagonal by the tilt.
    static func band(_ tilt: Tilt, size: CGSize, finish: FoilFinish) -> GradientLine {
        let centre = 0.5 + bandSweep * (tilt.x + tilt.y)
        let half = finish.bandWidth / 2
        return GradientLine(
            start: CGPoint(x: size.width * (centre - half), y: size.height * (centre - half)),
            end: CGPoint(x: size.width * (centre + half), y: size.height * (centre + half))
        )
    }

    /// The centre of the glare on a card of `size`: mid-card at rest, moving against the band.
    static func glareCentre(_ tilt: Tilt, size: CGSize) -> CGPoint {
        CGPoint(x: size.width * (0.5 + glareSweep * tilt.x), y: size.height * (0.5 + glareSweep * tilt.y))
    }

    /// How strong the light is: faint at rest, strongest at full tilt, like foil catching the light.
    static func alpha(_ tilt: Tilt, finish: FoilFinish) -> CGFloat {
        finish.restAlpha + (finish.peakAlpha - finish.restAlpha) * tilt.amount
    }

    /// Whether the light may move (ADR 0015 "Reduced motion"): not with Reduce Motion on (Android: animations removed),
    /// and not in Low Power Mode, which asks apps to stop work that is only decoration. Otherwise the light stays still
    /// at rest and no sensor runs.
    static func motionAllowed(reduceMotion: Bool, lowPower: Bool) -> Bool {
        !reduceMotion && !lowPower
    }

    private static func clampUnit(_ value: CGFloat) -> CGFloat { min(max(value, -1), 1) }
}
