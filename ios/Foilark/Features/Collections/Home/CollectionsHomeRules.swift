// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The Collections home's own types and rules. Android keeps them as top-level `internal` declarations in
/// `ui/collections/`; here they live in one namespace, so they never clash with the same helpers the set, collection
/// and card screens port for themselves.
enum CollectionsHome {}

extension CollectionsHome {
    /// The card on a binder's cover (#172): the copy the user picked while it is still in the binder, else the automatic
    /// cover. Port of `BinderCover` in `BinderCovers.kt`.
    struct BinderCover: Sendable, Hashable {
        let copy: CopyWithCard
        /// Whether the user picked `copy`; false for the automatic cover.
        let picked: Bool
    }

    /// `binderCover`: the cover of a binder holding `copies` (#172). The user's `pickedUuid` wins while that copy is
    /// still in the binder; a picked copy that left the binder falls back to the automatic cover rather than an empty
    /// one. The automatic cover is the most valuable copy, ranked like the binder's Value sort (the total's `currency`
    /// first, never comparing across currencies), so the cover and the top of the list agree. Without any price it is
    /// the first copy in list order (newest first) that has card art.
    static func binderCover(
        _ copies: [CopyWithCard], pickedUuid: String?, quotes: [Int64: PriceQuote], currency: String?
    ) -> BinderCover? {
        if let pickedUuid, let picked = copies.first(where: { $0.copy.uuid == pickedUuid }) {
            return BinderCover(copy: picked, picked: true)
        }
        let ranked = sortByValue(copies, quotes: quotes, totalCurrency: currency)
        let auto = ranked.first { quotes[$0.copy.id] != nil }
            ?? ranked.first { $0.card.imageUrl != nil }
            ?? ranked.first
        return auto.map { BinderCover(copy: $0, picked: false) }
    }

    /// `coverChoices`: the choices of the cover picker (#172), one per print in the binder, most valuable first like
    /// `binderCover`. The copy kept for a print is the picked one if it is among them, else the first in that order.
    static func coverChoices(
        _ copies: [CopyWithCard], pickedUuid: String?, quotes: [Int64: PriceQuote], currency: String?
    ) -> [CopyWithCard] {
        let ranked = sortByValue(copies, quotes: quotes, totalCurrency: currency)
        let picked = ranked.first { $0.copy.uuid == pickedUuid }
        var seen = Set<CardKey>()
        return ranked.compactMap { choice in
            guard seen.insert(choice.card.key).inserted else { return nil }
            if let picked, picked.card.key == choice.card.key { return picked }
            return choice
        }
    }

    /// `sortCopies(copies, CopySort.VALUE, quotes, totalCurrency)`: never compares amounts in different currencies.
    /// Copies priced in `totalCurrency` come first, then the other priced copies grouped by currency, then the copies
    /// without a price; within a group the highest price first. Stable, so equal copies keep their list order.
    static func sortByValue(_ copies: [CopyWithCard], quotes: [Int64: PriceQuote], totalCurrency: String?) -> [CopyWithCard] {
        func group(_ item: CopyWithCard) -> Int {
            guard let currency = quotes[item.copy.id]?.currency else { return 2 }
            return currency == totalCurrency ? 0 : 1
        }
        return copies.enumerated().sorted { a, b in
            let (ga, gb) = (group(a.element), group(b.element))
            if ga != gb { return ga < gb }
            let (qa, qb) = (quotes[a.element.copy.id], quotes[b.element.copy.id])
            // Kotlin `thenBy { currency }`: nulls first, but only the unpriced group has them, all alike.
            if let ca = qa?.currency, let cb = qb?.currency, ca != cb { return ca < cb }
            // `thenByDescending { amountMinor }`
            let (aa, ab) = (qa?.amountMinor ?? Int64.min, qb?.amountMinor ?? Int64.min)
            if aa != ab { return aa > ab }
            return a.offset < b.offset
        }
        .map(\.element)
    }

    /// `featuredSet` (#156): the set the user pinned while it is in the list, else the most valuable set. With no prices
    /// (or a tie) the earlier set in the list wins, so the cover never jumps at random.
    static func featuredSet(_ sets: [SetRowUi], pinnedId: String?) -> SetRowUi? {
        if let pinned = sets.first(where: { $0.completion.setId == pinnedId }) { return pinned }
        var best: SetRowUi?
        for row in sets where best == nil || (row.value?.amountMinor ?? 0) > (best?.value?.amountMinor ?? 0) {
            best = row
        }
        return best
    }

    /// `percentChange`: the relative change without sign, e.g. `12 %` in the user's locale; nil from a start of zero,
    /// and for a change that would round to `0 %`, which would contradict the arrow and the amount next to it (#173).
    static func percentChange(from: Int64, to: Int64, locale: Locale = .current) -> String? {
        guard from > 0 else { return nil }
        // BigDecimal.divide(from, 3, HALF_UP)
        let ratio = (Decimal(abs(to - from)) / Decimal(from)).rounded(scale: 3)
        guard ratio != 0 else { return nil }
        let format = NumberFormatter()
        format.numberStyle = .percent
        format.locale = locale
        format.maximumFractionDigits = ratio < Decimal(string: "0.1")! ? 1 : 0
        format.roundingMode = .halfEven
        return format.string(from: ratio as NSDecimalNumber)
    }

    /// `binderNameKey`: two binder names that differ only in case or outer spaces read as the same binder (#221).
    static func binderNameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private extension Decimal {
    /// Rounded half up to `scale` fraction digits (`RoundingMode.HALF_UP` for a non-negative value).
    func rounded(scale: Int) -> Decimal {
        var input = self
        var result = Decimal()
        NSDecimalRound(&result, &input, scale, .plain)
        return result
    }
}
