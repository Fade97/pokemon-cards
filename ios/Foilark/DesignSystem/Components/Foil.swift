// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The one foil edge (ADR 0014): a thin, still, horizontal band of four pale stops. It is a material cue, like the edge of
/// a holo card, and appears once per screen at most, on the featured set cover. Not for buttons, chips, bars or
/// backgrounds, and never animated. Decorative, so screen readers skip it.
struct FoilEdge: View {
    var body: some View {
        LinearGradient(colors: Pearl.foil, startPoint: .leading, endPoint: .trailing)
            .frame(maxWidth: .infinity)
            .frame(height: Spacing.foilEdge)
            .accessibilityHidden(true)
    }
}

/// The featured set cover (#97): a raised porcelain card with the foil edge along its top, clipped to the large corner.
/// Put the set title, the fanned artwork, the completion line and value inside. The whole cover is one button; give it
/// `onClickLabel` (e.g. "Open set") so VoiceOver says what a tap does.
struct FoilCover<Content: View>: View {
    private let onClickLabel: String?
    private let action: () -> Void
    private let content: Content

    init(onClickLabel: String? = nil, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.onClickLabel = onClickLabel
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                FoilEdge()
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Pearl.onSurface)
            .background(Pearl.surfaceContainer)
            .clipShape(RoundedRectangle.pearl(PearlShapes.large))
            .contentShape(RoundedRectangle.pearl(PearlShapes.large))
            .focusRing(RoundedRectangle.pearl(PearlShapes.large))
        }
        .buttonStyle(PearlPlainButtonStyle())
        .focusEffectDisabled()
        .accessibilityHint(onClickLabel ?? "")
    }
}

/// A button that adds no look of its own: the label is the whole control.
struct PearlPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.88 : 1)
    }
}
