// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

// ExpandMark.kt, FooterFade.kt, PlaceholderText.kt

/// A quiet mark on a picture that opens larger (#221): the card hero, the Review scan. Decorative; the tap and its label
/// belong to the picture under it.
struct ExpandMark: View {
    var size: CGFloat = 18

    init(size: CGFloat = 18) {
        self.size = size
    }

    var body: some View {
        PearlIconView(.expandView, size: size)
            .foregroundStyle(Pearl.onSurface)
            .padding(size / 3)
            .background(Pearl.surface.opacity(0.85), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Height of `FooterFade`; text that must stay readable above the footer keeps at least this much room under it.
let FooterFadeHeight: CGFloat = 32

/// A short fade from the page into a sticky footer (Review's Confirm bar, card detail's Add bar), so a line the footer
/// cuts reads as "more below" rather than as a rendering glitch (#218). Place it at the bottom of the scrolling area,
/// right above the footer; it takes no touches.
struct FooterFade: View {
    var body: some View {
        // Eased, solid for its last few points, so no half-cut glyph shows right on the footer's edge.
        LinearGradient(
            stops: [
                .init(color: Pearl.background.opacity(0), location: 0),
                .init(color: Pearl.background.opacity(0.8), location: 0.6),
                .init(color: Pearl.background, location: 0.85),
                .init(color: Pearl.background, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(maxWidth: .infinity)
        .frame(height: FooterFadeHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The sentence a placeholder screen shows about what will be there.
struct PlaceholderText: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .pearlText(.bodyLarge)
            .foregroundStyle(Pearl.onSurfaceVariant)
    }
}
