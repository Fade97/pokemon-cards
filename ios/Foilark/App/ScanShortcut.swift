// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The header shortcut (ADR 0014, `ScanShortcut` in `ui/components/AppBars.kt`): it always opens scanning, and says so
/// with the scan icon and the word "Scan". Never a bare plus. Plain SwiftUI until the design system's version lands.
struct ScanShortcut: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(LocalizedStringKey("shortcut_scan"), systemImage: TopLevelDestination.scan.systemImage)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(Pearl.seaGlass)
        }
        .accessibilityIdentifier("scanShortcut")
    }
}
