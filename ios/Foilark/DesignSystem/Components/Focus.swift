// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Pearl's focus ring (ADR 0014), from `Focus.kt`: a 2 pt line in `Pearl.focusRing`, 3 pt outside the control, drawn
/// while it has keyboard (or game controller) focus. Touch never focuses a button, so the ring does not show while
/// tapping. Apply it inside the button's label (the shared button styles do), where `isFocused` is the button's.
/// A negative `gap` draws the ring inside the control, for items that touch the screen edge (tab bar).
struct FocusRingModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let gap: CGFloat
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.overlay {
            if isFocused {
                shape
                    .inset(by: -(gap + 1))
                    .stroke(Pearl.focusRing, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// `Modifier.focusRing(shape, gap)`.
    func focusRing<S: InsettableShape>(_ shape: S, gap: CGFloat = 3) -> some View {
        modifier(FocusRingModifier(shape: shape, gap: gap))
    }
}
