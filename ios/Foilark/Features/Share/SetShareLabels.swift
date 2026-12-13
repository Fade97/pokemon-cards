// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The texts of the set share sheet that are built, not just looked up: port of the private helpers at the end of
/// `SetShareViews.kt` (`progressText`, `checklistText`, `scopedName`, `spokenLanguages`, `mapDescription`, …). The
/// English strings are Android's, keyed by the Android names in `Localizable.xcstrings`.
enum SetShareLabels {
    private static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key)
    }

    private static func format(_ key: String.LocalizationValue, _ arguments: CVarArg...) -> String {
        String(format: String(localized: key), arguments: arguments)
    }

    /// "87/165 · Secret rares 3/42", as the set screen's header: the secret count shows even at 0, so a slot map that
    /// runs past 165 adds up for whoever sees it (#218). "· 3 secret rares" when the catalog does not know the secret total.
    static func progressText(_ data: SetShareData) -> String {
        let progress = data.progress
        let base = format("set_share_progress", progress.base, progress.printedTotal)
        let secretTotal = progress.secret + data.missing.secret
        if data.missing.secret > 0 {
            return base + " · " + format("collections_secret_of", progress.secret, secretTotal)
        }
        if progress.secret > 0 {
            return base + " · " + SearchLabels.plural("set_share_secret", progress.secret)
        }
        return base
    }

    /// The set's name with the languages the picture covers, "151 (DE, EN)", as the preview shows them (#221).
    static func scopedName(_ data: SetShareData) -> String {
        data.languages.map { "\(data.setName) (\($0))" } ?? data.setName
    }

    /// The map's languages by name, "German and English", for the sheet's own text and VoiceOver (#250).
    static func spokenLanguages(_ data: SetShareData, locale: Locale = UiLocale.current) -> String {
        SearchLabels.languageList(data.languageCodes, and: text("collections_and"), locale: locale)
    }

    /// `scopedName` with the languages by name, for VoiceOver: "151, German and English".
    static func spokenName(_ data: SetShareData, locale: Locale = UiLocale.current) -> String {
        data.languageCodes.isEmpty ? scopedName(data) : "\(data.setName), \(spokenLanguages(data, locale: locale))"
    }

    static func missingCount(_ data: SetShareData) -> String {
        SearchLabels.plural("set_share_missing_count", data.missingLines.count)
    }

    /// The plain-text checklist (#170): a heading line, every missing card, the star's meaning, and where it came from.
    static func checklistText(_ data: SetShareData) -> String {
        var lines = [format("set_share_text_heading", scopedName(data), missingCount(data))]
        lines += SetShare.checklistLines(data.missingLines)
        if data.anyWanted { lines.append(text("set_share_wanted_note")) }
        lines.append(text("set_share_text_footer"))
        return lines.joined(separator: "\n")
    }

    /// "Nov 7, 2026": `DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)` of the completion day.
    static func formatDate(_ date: LocalDate, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var parts = DateComponents()
        parts.year = date.year
        parts.month = date.month
        parts.day = date.day
        parts.hour = 12
        guard let day = calendar.date(from: parts) else { return date.description }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: day)
    }

    /// "Completed Nov 7, 2026", or "Main set completed …" while secret rares are still open.
    static func completedOn(_ data: SetShareData, date: LocalDate, locale: Locale = .current) -> String {
        format(
            data.missing.secret > 0 ? "set_share_main_completed_on" : "set_share_completed_on",
            formatDate(date, locale: locale)
        )
    }

    /// The overline of the slot map: "My set", or on a certificate "Set complete" / "Main set complete" (#250).
    static func mapOverline(_ data: SetShareData) -> String {
        guard data.completedOn != nil else { return text("set_share_map_overline") }
        return data.missing.secret > 0 ? text("set_share_certificate_main_overline") : text("set_share_certificate_overline")
    }

    /// What VoiceOver says for the slot map (#250): counts in words, not "7/165", and on a certificate its status and
    /// date: "Slot map of 151 (DE, EN): 7 of 165 main-set cards owned, 0 of 42 secret rares owned".
    static func mapDescription(_ data: SetShareData, locale: Locale = .current) -> String {
        let progress = data.progress
        let secretTotal = progress.secret + data.missing.secret
        var parts = [format("set_share_main_owned_description", progress.base, progress.printedTotal)]
        if data.missing.secret > 0 {
            parts.append(format("set_share_secret_owned_description", progress.secret, secretTotal))
        } else if progress.secret > 0 {
            parts.append(SearchLabels.plural("set_share_secret", progress.secret))
        }
        if let date = data.completedOn { parts.append(completedOn(data, date: date, locale: locale)) }
        // Identity, progress and language rule only: the numbers themselves are in the numbers toggle, ten to a
        // VoiceOver stop, not read out twice (#250).
        var sentences = [format("set_share_map_description", spokenName(data), parts.joined(separator: ", "))]
        if data.multilingual { sentences.append(text("set_share_legend_any_language")) }
        return sentences.joined(separator: ". ")
    }

    static func missingDescription(_ data: SetShareData) -> String {
        format("set_share_missing_description", spokenName(data), missingCount(data))
    }

    static func description(_ data: SetShareData, tab: SetShareTab) -> String {
        tab == .map ? mapDescription(data) : missingDescription(data)
    }

    /// The caption under the preview.
    static func caption(_ caption: SetShare.Caption, data: SetShareData) -> String {
        switch caption {
        case .mapLanguages: return format("set_share_map_caption_languages", spokenLanguages(data))
        case .mapNoArt: return text("set_share_map_no_art")
        case .noArt: return text("set_share_no_art")
        case .cutNote(let shown): return format("set_share_cut_note", shown)
        }
    }

    /// The numbers toggle's label, which names the list it opens, owned or missing, by the same rule that picks it (#250).
    static func numbersToggle(ownedList: Bool, shown: Bool) -> String {
        switch (ownedList, shown) {
        case (true, true): return text("set_share_hide_owned_numbers")
        case (true, false): return text("set_share_show_owned_numbers")
        case (false, true): return text("set_share_hide_missing_numbers")
        case (false, false): return text("set_share_show_missing_numbers")
        }
    }
}
