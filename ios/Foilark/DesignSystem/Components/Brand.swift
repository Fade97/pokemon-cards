// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The Foilark mark on its own (a card with a curved foil sweep, design/logo), e.g. on an empty state. Decorative.
struct LumifoilMark: View {
    var size: CGFloat = 26

    init(size: CGFloat = 26) {
        self.size = size
    }

    var body: some View {
        PearlIconView(.foilarkMark, size: size)
            .foregroundStyle(Pearl.mark)
    }
}

/// The app wordmark: the Foilark mark and the lower-case app name ("foilark") in Schibsted (ADR 0014). It scales with
/// the text size. Screen readers hear the app name once, as a heading.
struct LumifoilWordmark: View {
    /// The wordmark's 24 pt at the default text size, as a fixed floor so it does not grow with the setting.
    private static let minimumSize: CGFloat = 24
    @ScaledMetric(relativeTo: .title2) private var scaledSize: CGFloat = 24

    init() {}

    var body: some View {
        HStack(spacing: 9) {
            LumifoilMark()
            // One line always: at 2x text size on a 360 pt phone it broke into "foilar" and "k" next to the header
            // buttons (#101). It shrinks to fit instead, at most down to its size at the default text setting.
            Text(verbatim: "foilark")
                .pearlText(.wordmark)
                .foregroundStyle(Pearl.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(min(1, Self.minimumSize / scaledSize))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "app_name"))
        .accessibilityAddTraits(.isHeader)
    }
}
