// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/packs/LanguagePickerScreen.kt`, the first-run language picker (#39). "Not now" answers it, as on
/// Android. Replaced by the Packs feature, which calls `AppContainer.finishLanguagePicker()` when done.
struct LanguagePickerView: View {
    @Environment(AppContainer.self) private var container

    var body: some View {
        ComingSoonView(
            title: Text("packs_picker_title"),
            actions: [(String(localized: "packs_picker_later"), { container.finishLanguagePicker() })]
        )
        .accessibilityIdentifier("languagePicker")
    }
}
