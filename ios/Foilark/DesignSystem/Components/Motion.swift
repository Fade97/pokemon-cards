// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// Motion in Pearl (`Motion.kt`, #166). When the user turns motion off (Settings → Accessibility → Motion → Reduce
/// Motion; Android: "Remove animations") motion that only explains a change, such as a card springing back or sliding
/// away, snaps instead; motion under the finger still follows the finger. Read the setting with
/// `@Environment(\.accessibilityReduceMotion)`, which follows it live like `rememberReducedMotion()` does.
enum PearlMotion {
    /// Durations in seconds.
    enum Duration {
        static let quick: Double = 0.15
        static let standard: Double = 0.25
        static let slow: Double = 0.4
    }

    /// The standard curve: starts quickly and settles softly (Material's "standard decelerate").
    static let standard = Animation.timingCurve(0.0, 0.0, 0.0, 1.0, duration: Duration.standard)
    static let quick = Animation.timingCurve(0.0, 0.0, 0.0, 1.0, duration: Duration.quick)
    static let slow = Animation.timingCurve(0.0, 0.0, 0.0, 1.0, duration: Duration.slow)

    /// A spring for things that let go and come back (the viewer card after a drag).
    static let spring = Animation.spring(response: 0.4, dampingFraction: 0.75)

    /// An animator duration scale of 0 means no animations (`isReducedMotion(animatorDurationScale)` on Android).
    static func isReducedMotion(animatorDurationScale: Float) -> Bool {
        animatorDurationScale == 0
    }

    /// The animation to use, or `nil` (no animation) when motion is reduced.
    static func animation(_ animation: Animation, reduced: Bool) -> Animation? {
        reduced ? nil : animation
    }

    /// Whether Reduce Motion is on right now. Views prefer `@Environment(\.accessibilityReduceMotion)`.
    @MainActor static var isReduced: Bool {
        UIAccessibility.isReduceMotionEnabled
    }
}

struct PearlAnimationModifier<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(PearlMotion.animation(animation, reduced: reduceMotion), value: value)
    }
}

extension View {
    /// `.animation(_, value:)` that snaps when Reduce Motion is on.
    func pearlAnimation<Value: Equatable>(_ animation: Animation = PearlMotion.standard, value: Value) -> some View {
        modifier(PearlAnimationModifier(animation: animation, value: value))
    }
}

/// `withAnimation` that snaps when `reduced` (read it from `@Environment(\.accessibilityReduceMotion)`).
@MainActor
func withPearlAnimation<T>(
    _ animation: Animation = PearlMotion.standard,
    reduced: Bool,
    _ body: () throws -> T
) rethrows -> T {
    try withAnimation(PearlMotion.animation(animation, reduced: reduced), body)
}
