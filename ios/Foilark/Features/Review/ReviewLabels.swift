// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The texts of the review screen that are built, not just looked up. Port of the label helpers at the end of
/// `ReviewScreen.kt` (`finishLabel`, `editionLabel`, `conditionLabel`, `reasonExplanation`) and of the sentences its
/// footer assembles. Kept in an enum of their own so they do not clash with the helpers of other features.
enum ReviewLabels {
    /// A string of `Localizable.xcstrings` by a key that is only known at run time.
    static func text(_ key: String) -> String {
        String(localized: String.LocalizationValue(key))
    }

    static func finish(_ finish: Finish) -> String {
        switch finish {
        case .normal: String(localized: "review_finish_normal")
        case .holo: String(localized: "review_finish_holo")
        case .reverseHolo: String(localized: "review_finish_reverse_holo")
        case .other: String(localized: "review_finish_other")
        }
    }

    static func edition(_ edition: Edition) -> String {
        switch edition {
        case .unlimited: String(localized: "review_edition_unlimited")
        case .firstEdition: String(localized: "review_edition_first")
        case .shadowless: String(localized: "review_edition_shadowless")
        }
    }

    static func condition(_ condition: Condition) -> String {
        switch condition {
        case .nearMint: String(localized: "review_condition_nm")
        case .lightlyPlayed: String(localized: "review_condition_lp")
        case .moderatelyPlayed: String(localized: "review_condition_mp")
        case .heavilyPlayed: String(localized: "review_condition_hp")
        case .poor: String(localized: "review_condition_poor")
        }
    }

    /// Why the scan is in the queue (`reasonExplanation`).
    static func reasonExplanation(_ reason: ReviewReason) -> String {
        switch reason {
        case .numberNotRead: String(localized: "review_why_number_not_read")
        case .numberDiffers: String(localized: "review_why_number_differs")
        case .similarCards: String(localized: "review_why_similar_cards")
        case .checkVariant: String(localized: "review_why_check_variant")
        }
    }

    /// The notice under the header: similar matches that differ only in their language get the one clue to check (#221).
    static func explanation(reason: ReviewReason, differences: CandidateDifferences) -> String {
        let languageOnly = reason == .similarCards && differences.language && !differences.number && !differences.set
        return languageOnly ? String(localized: "review_why_language_only") : reasonExplanation(reason)
    }

    /// "1 of 3", the bar's counter.
    static func position(_ position: Int, of total: Int) -> String {
        String(format: String(localized: "review_position"), position, total)
    }

    /// "2×\u{00A0}Holo, Near mint" (`collections_copy_line`).
    static func copyLine(quantity: Int, _ text: String) -> String {
        String(format: String(localized: "collections_copy_line"), quantity, text)
    }

    /// The chosen card in the footer, "025/165 Pikachu": the set or language too when that is what tells the matches
    /// apart, so two prints of "025/165 Pikachu" never read the same there (#250).
    static func chosenCard(_ chosen: ReviewCandidate, differences: CandidateDifferences) -> String {
        [
            "\(numberWithTotal(chosen.card.localId, chosen.set.printedTotal)) \(chosen.card.name)",
            differences.set ? chosen.set.name : nil,
            differences.language ? SearchLabels.languageName(chosen.card.language) : nil,
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    /// The set and language line of a candidate: "151, German" (`review_set_language`).
    static func setAndLanguage(set: String, language: String) -> String {
        String(format: String(localized: "review_set_language"), set, SearchLabels.languageName(language))
    }

    /// The footer's one line saying what Confirm saves ("Confirm adds 1× Holo, Near mint."), or nil while the variant is
    /// still to be picked (the footer then asks for it). Values nobody picked are the defaults, and say so: the camera
    /// did not read them (#218). With some picked, each untouched one is marked on its own, so a default never passes
    /// for a checked value.
    static func confirmSummary(draft: ReviewDraft, card: String?) -> String? {
        guard let finish = draft.finish, let edition = draft.edition else { return nil }
        let defaults = !draft.finishChosen && !draft.editionChosen && !draft.conditionChosen
        func mark(_ text: String, chosen: Bool) -> String {
            defaults || chosen ? text : String(format: String(localized: "review_default_mark"), text)
        }
        let finishText = mark(Self.finish(finish), chosen: draft.finishChosen)
        // Unlimited is the quiet default and left out, unless the user picked it: then it is part of the copy.
        let print = edition == .unlimited && !draft.editionChosen
            ? finishText
            : mark(Self.edition(edition), chosen: draft.editionChosen) + " " + finishText
        // The condition in the form's words ("Near mint"), so the summary matches the chips below (#218). "Near mint"
        // stays on one line (#250).
        let condition = mark(Self.condition(draft.condition).replacingOccurrences(of: " ", with: "\u{00A0}"), chosen: draft.conditionChosen)
        let saved = copyLine(quantity: draft.quantity, "\(print), \(condition)")
        let key: String
        switch (card == nil, defaults) {
        case (true, true): key = "review_confirm_adds_defaults"
        case (true, false): key = "review_confirm_adds"
        case (false, true): key = "review_confirm_adds_card_defaults"
        case (false, false): key = "review_confirm_adds_card"
        }
        let format = String(localized: String.LocalizationValue(key))
        return card.map { String(format: format, $0, saved) } ?? String(format: format, saved)
    }

    /// The state next to a choice group's heading: "default" until the user picks one, "your choice" after, "check this"
    /// when the item needs a pick before Confirm.
    static func choiceState(selected: Bool, chosen: Bool) -> String {
        let key = !selected ? "variant_state_check" : chosen ? "variant_state_chosen" : "variant_state_default"
        return String(localized: String.LocalizationValue(key))
    }

    /// "2 added, 1 skipped." (`review_done_summary` over the two plurals).
    static func doneSummary(confirmed: Int, skipped: Int) -> String {
        String(
            format: String(localized: "review_done_summary"),
            SearchLabels.plural("review_done_added", confirmed),
            SearchLabels.plural("review_done_skipped", skipped)
        )
    }
}
