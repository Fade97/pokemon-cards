// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The language the app's texts are in, from the `ui_locale` string of the localization iOS picked (#250). Port of
/// `ui/UiLocale.kt`: language and market names are formatted in it, so an English screen on a German phone says
/// "German", not "Deutsch". While the app has English strings only, this is English on every phone; a translation
/// sets its own `ui_locale`.
enum UiLocale {
    static let current: Locale = locale(tag: String(localized: "ui_locale", defaultValue: "en"))

    /// Android `Locale.forLanguageTag`: an empty or unusable tag falls back to English.
    static func locale(tag: String) -> Locale {
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? Locale(identifier: "en") : Locale(identifier: trimmed)
    }
}
