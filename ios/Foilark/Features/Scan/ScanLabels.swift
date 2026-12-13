// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The Scan screen's built texts (Android `ScanScreen.kt` helpers, `CopyLabels.kt`, the review labels). In an enum of
/// their own so they never clash with other features' helpers of the same name.
enum ScanLabels {
    /// A string of `Localizable.xcstrings` by its Android name, with `String(format:)` arguments.
    static func string(_ key: String, _ args: any CVarArg...) -> String {
        let format = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        return args.isEmpty ? format : String(format: format, locale: UiLocale.current, arguments: args)
    }

    /// A plural string (Android `pluralStringResource`): the variation for `count`, formatted with `count` first.
    static func plural(_ key: String, _ count: Int, _ more: any CVarArg...) -> String {
        let format = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: UiLocale.current, arguments: [count as any CVarArg] + more)
    }

    /// "German" for `de`, in the UI language; the code upper-cased when the system knows no name.
    static func languageName(_ code: String, locale: Locale = UiLocale.current) -> String {
        let name = locale.localizedString(forLanguageCode: code) ?? ""
        guard !name.isEmpty else { return code.uppercased() }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// Android `formatDate`: the medium date style, "Nov 24, 2026".
    static func formatDate(_ instant: Instant, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = UiLocale.current
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: instant.date)
    }

    /// The date kept on one line, as Android replaces its spaces with no-break spaces (#218).
    static func formatDateNoBreak(_ instant: Instant) -> String {
        formatDate(instant).replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// Android `Formatter.formatShortFileSize`: "12 MB".
    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// The main market for the stored preference (Android `primaryPriceSource`): the choice, or the region's market.
    static func priceSource(_ preference: PriceSourcePreference, locale: Locale = .current) -> PriceSource {
        // The app's `PriceSourcePreference` shadows FoilarkCore's; the rule is `PriceRegion.effective`.
        switch preference {
        case .auto: return PriceRegion.defaultSource(locale: locale)
        case .cardmarket: return .cardmarket
        case .tcgplayer: return .tcgplayer
        }
    }

    /// "006/165 Charizard ex" for messages and VoiceOver.
    static func cardTitle(_ card: RefCard) -> String {
        "\(numberWithTotal(card.localId, card.official)) \(card.name)"
    }

    /// Short reason for the tray ("Saved for review: …").
    static func reasonKey(_ reason: ReviewReason) -> String {
        switch reason {
        case .numberNotRead: "review_reason_number_not_read"
        case .numberDiffers: "review_reason_number_differs"
        case .similarCards: "review_reason_similar_cards"
        case .checkVariant: "review_reason_check_variant"
        }
    }

    static func finishKey(_ finish: Finish) -> String {
        switch finish {
        case .normal: "review_finish_normal"
        case .holo: "review_finish_holo"
        case .reverseHolo: "review_finish_reverse_holo"
        case .other: "review_finish_other"
        }
    }

    static func editionKey(_ edition: Edition) -> String {
        switch edition {
        case .unlimited: "review_edition_unlimited"
        case .firstEdition: "review_edition_first"
        case .shadowless: "review_edition_shadowless"
        }
    }

    static func conditionKey(_ condition: Condition) -> String {
        switch condition {
        case .nearMint: "review_condition_nm"
        case .lightlyPlayed: "review_condition_lp"
        case .moderatelyPlayed: "review_condition_mp"
        case .heavilyPlayed: "review_condition_hp"
        case .poor: "review_condition_poor"
        }
    }

    /// "€8.40 · Cardmarket trend": the hit's price with its market, as the card screen names it.
    static func priceLine(_ quote: PriceQuote) -> String {
        let amount = Money.format(quote.amountMinor, currency: quote.currency, locale: UiLocale.current)
        let line = string(quote.source == .cardmarket ? "scan_price_cardmarket" : "scan_price_tcgplayer", amount)
        // With its date, like every other price: a cached quote must not pass for today's (#218).
        guard let date = quote.priceDate else { return line }
        return string("scan_price_dated", line, formatDateNoBreak(date))
    }

    /// The market's name on a value: "Cardmarket trend, all languages" / "TCGplayer market".
    static func marketLabel(_ source: PriceSource) -> String {
        string(source == .cardmarket ? "price_label_cardmarket" : "price_label_tcgplayer")
    }

    /// "37 added this session · 3 need checking" (#161): added and queued apart, the queued part only when any.
    static func sessionCount(_ tray: ScanTray) -> [String] {
        var parts = [plural("scan_session_added", tray.added)]
        if tray.queued > 0 { parts.append(plural("scan_session_queued", tray.queued)) }
        return parts
    }

    /// "€48.20 · Cardmarket trend, all languages, oldest price Nov 24, 2026 · 2 without a EUR price" (#162, #250). With
    /// no price at all it says only "3 without a EUR price", never €0.00; nil before anything was added.
    static func sessionValue(_ value: CollectionValue, date: Instant?) -> [String]? {
        let unpriced = value.unpricedCopies > 0
            ? plural("scan_session_unpriced", value.unpricedCopies, value.currency)
            : nil
        if value.pricedCopies == 0 { return unpriced.map { [$0] } }
        let day = date.map(formatDateNoBreak)
        let dated = day.map { value.pricedCopies > 1 ? string("price_oldest_short", $0) : $0 }
        let basis = ([marketLabel(value.source)] + [dated].compactMap { $0 }).joined(separator: ", ")
        return [Money.format(value.amountMinor, currency: value.currency, locale: UiLocale.current), basis] + [unpriced].compactMap { $0 }
    }

    /// "151 (EN)": the set and the language its milestone counts.
    static func milestoneSetLabel(_ milestone: Milestone) -> String {
        "\(milestone.set.name) (\(milestone.language.uppercased()))"
    }

    /// The threshold of the hit reveal in `source`'s own currency: "€20" / "$20".
    static func revealThreshold(_ source: PriceSource) -> String {
        let threshold = HitReveal.threshold(source)
        return Money.formatWhole(threshold.amountMinor, currency: threshold.currency, locale: UiLocale.current)
    }
}
