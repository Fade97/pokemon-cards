// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// Where a Pro price chart's data stands. Android `HistoryStatus`.
enum HistoryStatus: Sendable, Hashable {
    /// Fetching the range for the first time.
    case loading
    case ready
    /// The backend could not be reached; cached history (if any) is shown.
    case failed
    /// The backend refused the Pro token (or there is none).
    case refused

    /// `HistoryRefresh` → status, as `HistoryChart` maps it.
    init(_ refresh: HistoryRefresh) {
        switch refresh {
        case .updated: self = .ready
        case .notPro: self = .refused
        case .failed: self = .failed
        }
    }
}

/// A price chart: the points of one range in one currency. Nil in a screen's state means no Pro, no chart. Android
/// `HistoryUiState`.
struct HistoryUiState: Sendable, Hashable {
    var range: HistoryRange
    var points: [PricePoint]
    var currency: String
    var status: HistoryStatus

    /// The note under the chips while there are fewer than two days to draw (`PriceHistoryBlock`).
    var note: String {
        switch status {
        case .loading: PriceLabels.string("history_loading")
        case .failed: PriceLabels.string("history_failed")
        case .refused: PriceLabels.string("history_refused")
        case .ready: PriceLabels.string("history_empty")
        }
    }
}

extension HistoryRange {
    /// The chip label (`HistoryRange.label`).
    var chipLabel: String {
        switch self {
        case .month: PriceLabels.string("history_range_month")
        case .quarter: PriceLabels.string("history_range_quarter")
        case .year: PriceLabels.string("history_range_year")
        }
    }
}

/// "+$1.20 (+12%) since Aug 18, 2026" over a chart's range, green up, red down (Android `ChangeLine`).
struct HistoryChange: Sendable, Hashable {
    let text: String
    let direction: PriceDirection

    init(first: PricePoint, last: PricePoint, currency: String, locale: Locale = .current) {
        let delta = last.amountMinor - first.amountMinor
        let sign = delta > 0 ? "+" : delta < 0 ? "−" : "±"
        let amount = sign + Money.format(Int64(delta.magnitude), currency: currency, locale: locale)
        let percent = PriceLabels.percentChange(from: first.amountMinor, to: last.amountMinor, locale: locale).map { " (\(sign)\($0))" } ?? ""
        text = PriceLabels.format("history_change", amount + percent, PriceLabels.date(first.date, locale: locale))
        direction = .of(startMinor: first.amountMinor, endMinor: last.amountMinor)
    }
}

/// The data of a price chart (Android `PriceChart`), mapped for Swift Charts: one entry per day with a price, placed by
/// date so a gap in the data shows as a longer segment; the lowest and highest amount for the labels on the right, the
/// first and last date under it, and what VoiceOver says. Nil for fewer than two days.
struct PriceChartData: Sendable, Hashable {
    struct Entry: Sendable, Hashable, Identifiable {
        let day: LocalDate
        let amountMinor: Int64

        var id: Int64 { day.epochDay }
        /// The day as a chart position: its UTC midnight.
        var date: Date { day.startOfDayUTC.date }
        /// Major units for the y axis.
        var amount: Double { Double(amountMinor) / 100 }
    }

    let entries: [Entry]
    let currency: String
    let minMinor: Int64
    let maxMinor: Int64

    init?(points: [PricePoint], currency: String) {
        guard points.count >= 2 else { return nil }
        entries = points.map { Entry(day: $0.date, amountMinor: $0.amountMinor) }
        self.currency = currency
        minMinor = points.map(\.amountMinor).min()!
        maxMinor = points.map(\.amountMinor).max()!
    }

    var first: Entry { entries[0] }
    var last: Entry { entries[entries.count - 1] }

    /// The y range: the lowest amount on the bottom rule, the highest on the top one. A flat line sits in the middle.
    var yDomain: ClosedRange<Double> {
        let low = Double(minMinor) / 100
        let high = Double(maxMinor) / 100
        if minMinor == maxMinor {
            let pad = max(abs(low) * 0.05, 0.01)
            return (low - pad)...(high + pad)
        }
        return low...high
    }

    /// The x range from the first to the last day, at least one day long.
    var xDomain: ClosedRange<Date> {
        let start = first.date
        let end = max(last.date, start.addingTimeInterval(86_400))
        return start...end
    }

    /// The entry nearest to a scrubbed position (Swift Charts' `chartXSelection`).
    func entry(nearest date: Date) -> Entry {
        entries.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }!
    }

    func formattedAmount(_ minor: Int64, locale: Locale = .current) -> String {
        Money.format(minor, currency: currency, locale: locale)
    }

    /// "Price chart from Aug 18, 2026 to Nov 16, 2026: $1.00 to $1.12, lowest $0.95, highest $1.20"
    /// (`history_chart_description`).
    func accessibilitySummary(locale: Locale = .current) -> String {
        PriceLabels.format(
            "history_chart_description",
            PriceLabels.date(first.day, locale: locale),
            PriceLabels.date(last.day, locale: locale),
            formattedAmount(first.amountMinor, locale: locale),
            formattedAmount(last.amountMinor, locale: locale),
            formattedAmount(minMinor, locale: locale),
            formattedAmount(maxMinor, locale: locale)
        )
    }

    /// What a scrubbed point says: "$1.05 · Sep 2, 2026".
    func scrubLabel(_ entry: Entry, locale: Locale = .current) -> String {
        formattedAmount(entry.amountMinor, locale: locale) + PartSeparator + PriceLabels.date(entry.day, locale: locale)
    }
}
