// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The database could not be opened at launch (review d5a/d5b): the collection is unreadable, not empty, so the app
/// says so instead of showing empty tabs, and offers to try again. The file itself is left alone. Pearl's full-screen
/// state, in the words of Android's failure notices ("The card list on this device could not be read.").
struct StartupErrorScreen: View {
    let onRetry: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("startup_error_title")
                    .pearlText(.headlineMedium)
                    .foregroundStyle(Pearl.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                StatusNotice(String(localized: "startup_error_message"), tone: .error, announce: true)
                Text("startup_error_hint")
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                PrimaryButton(String(localized: "startup_error_retry"), fillWidth: true, action: onRetry)
                    .accessibilityIdentifier("startup.retry")
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.xl)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Pearl.background.ignoresSafeArea())
    }
}

#Preview {
    StartupErrorScreen {}
}
