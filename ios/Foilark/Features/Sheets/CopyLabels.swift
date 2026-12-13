// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The words for a copy's print and state (Android `ui/collections/CopyLabels.kt`). Android has them as extension
/// functions (`Finish.label()`, `copyDescription(copy)`); here they live in one enum, so another feature that needs
/// the same helper finds it by its Kotlin name under `CopyLabels` and the extensions never clash.
enum CopyLabels {
    /// A string of `Localizable.xcstrings` by its Android name.
    private static func string(_ key: String) -> String { NSLocalizedString(key, comment: "") }

    static func finish(_ finish: Finish) -> String {
        switch finish {
        case .normal: string("finish_normal")
        case .holo: string("finish_holo")
        case .reverseHolo: string("finish_reverse_holo")
        case .other: string("finish_other")
        }
    }

    static func edition(_ edition: Edition) -> String {
        switch edition {
        case .unlimited: string("edition_unlimited")
        case .firstEdition: string("edition_first")
        case .shadowless: string("edition_shadowless")
        }
    }

    /// In full words everywhere ("Lightly played"), as Review has them: "LP" was read out as letters (#218).
    static func condition(_ condition: Condition) -> String {
        switch condition {
        case .nearMint: string("review_condition_nm")
        case .lightlyPlayed: string("review_condition_lp")
        case .moderatelyPlayed: string("review_condition_mp")
        case .heavilyPlayed: string("review_condition_hp")
        case .poor: string("review_condition_poor")
        }
    }

    /// `Grader.displayName()`: the grader's name, "Other" for the catch-all.
    static func graderName(_ grader: Grader) -> String {
        grader == .other ? string("grader_other") : grader.rawValue
    }

    /// "1st edition Holo, PSA 9" or "Reverse holo, NM": the print and state of a copy in one line.
    static func copyDescription(_ copy: OwnedCopyEntity) -> String {
        var parts: [String] = []
        let finishText = finish(copy.finish)
        parts.append(copy.edition == .unlimited ? finishText : edition(copy.edition) + " " + finishText)
        if let grader = copy.grader {
            parts.append([graderName(grader), copy.grade].compactMap { $0 }.joined(separator: " "))
        } else if let condition = copy.condition {
            parts.append(self.condition(condition))
        }
        return parts.joined(separator: ", ")
    }

    /// Language code to its name in the UI language: `de` → "German" (`SearchLabels` has it for the search screen).
    static func languageName(_ code: String, locale: Locale = UiLocale.current) -> String {
        SearchLabels.languageName(code, locale: locale)
    }

    /// "English and German" for the set header; the conjunction only for two items, commas before the last of more.
    static func languageList(_ codes: [String], and conjunction: String, locale: Locale = UiLocale.current) -> String {
        SearchLabels.languageList(codes, and: conjunction, locale: locale)
    }

    /// `formatDate`: the medium date style of the phone's region ("Mar 12, 2026"). A `LocalDate` has no zone, so it is
    /// formatted as the UTC day it names.
    static func formatDate(_ date: LocalDate, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: Date(timeIntervalSince1970: Double(date.epochDay) * 86_400))
    }
}
