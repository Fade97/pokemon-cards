// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Escape closes a sheet when a hardware keyboard is attached (iPad, Mac, Simulator with the keyboard connected), as it
/// does a dialog everywhere else. A sheet's content is the place to put it: `dismiss` is then the sheet's own. The
/// shortcut sits on a hidden button, so it is neither drawn nor read out; VoiceOver users close a sheet with the
/// two-finger scrub (escape gesture) and everyone else with the handle or a swipe.
struct EscapeDismissModifier: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.background {
            Button(action: { dismiss() }, label: { Color.clear })
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Escape dismisses the enclosing sheet; apply it to the sheet's content.
    func escapeDismisses() -> some View {
        modifier(EscapeDismissModifier())
    }
}
