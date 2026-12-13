// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// Placeholder home screen of the skeleton build: wordmark, "iOS preview" chip, version.
struct HomeView: View {
    var body: some View {
        ZStack {
            Pearl.paper.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("foilark")
                    .font(.system(size: 56, weight: .semibold))
                    .tracking(-0.04 * 56)
                    .foregroundStyle(Pearl.ink)
                    .accessibilityLabel("Foilark")
                    .accessibilityIdentifier("wordmark")

                Text("iOS preview")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Pearl.onSelection)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Pearl.selection, in: Capsule())
                    .accessibilityIdentifier("previewChip")

                Text("Version \(FoilarkCore.version)")
                    .font(.footnote)
                    .foregroundStyle(Pearl.sub)
            }
            .padding(24)
        }
    }
}

#Preview {
    HomeView()
}
