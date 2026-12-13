// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The collection detail's own types and rules (a custom collection or All cards, Android `CollectionDetailScreen.kt`
/// and the matching parts of `CollectionsViewModels.kt` and `BinderCovers.kt`). Android keeps them as top-level
/// `internal` declarations in `ui/collections/`; here they live in one namespace, so they never clash with the same
/// helpers the other Collections screens port for themselves.
enum CollectionDetail {}

extension CollectionDetail {
    /// How the copies of a collection are ordered (Android `CopySort`). Value is the default.
    enum CopySort: String, CaseIterable, Sendable, Hashable {
        case value
        case number
        case newest

        /// The key of the chip's label in `Localizable.xcstrings`.
        var labelKey: String {
            switch self {
            case .value: "collections_sort_value"
            case .number: "collections_sort_number"
            case .newest: "collections_sort_newest"
            }
        }
    }

    /// `sortCopies`: Value never compares amounts in different currencies: copies priced in `totalCurrency` (the
    /// currency of the list's total) come first, then the other priced copies grouped by currency, then the copies
    /// without a price. Within a group the highest price comes first. Without `totalCurrency` the priced copies are
    /// grouped by currency only. Number orders by set name, then by collector number as sets list them; Newest is the
    /// All Cards order. Every sort is stable, so equal copies keep their list order.
    static func sortCopies(
        _ copies: [CopyWithCard],
        sort: CopySort,
        quotes: [Int64: PriceQuote] = [:],
        totalCurrency: String? = nil
    ) -> [CopyWithCard] {
        let order: (CopyWithCard, CopyWithCard) -> Bool
        switch sort {
        case .value:
            func group(_ item: CopyWithCard) -> Int {
                guard let currency = quotes[item.copy.id]?.currency else { return 2 }
                return currency == totalCurrency ? 0 : 1
            }
            order = { a, b in
                let (ga, gb) = (group(a), group(b))
                if ga != gb { return ga < gb }
                let (qa, qb) = (quotes[a.copy.id], quotes[b.copy.id])
                // `thenBy { currency }`: only the unpriced group has nils, and they are all alike.
                if let ca = qa?.currency, let cb = qb?.currency, ca != cb { return ca < cb }
                // `thenByDescending { amountMinor }`
                let (aa, ab) = (qa?.amountMinor ?? Int64.min, qb?.amountMinor ?? Int64.min)
                return aa > ab
            }
        case .newest:
            order = { CollectionRules.newestFirst($0.copy, $1.copy) }
        case .number:
            order = { a, b in
                // Kotlin `String.compareTo`: UTF-16 code units.
                if a.set.name != b.set.name { return a.set.name.utf16.lexicographicallyPrecedes(b.set.name.utf16) }
                let (ka, kb) = (slotNumberKey(a.card.localId), slotNumberKey(b.card.localId))
                return ka != kb && printOrderLess(ka, kb)
            }
        }
        return copies.enumerated().sorted { a, b in
            if order(a.element, b.element) { return true }
            if order(b.element, a.element) { return false }
            return a.offset < b.offset
        }
        .map(\.element)
    }

    /// The card on a binder's cover (#172): the copy the user picked while it is still in the binder, else the
    /// automatic cover. Port of `BinderCover`.
    struct BinderCover: Sendable, Hashable {
        let copy: CopyWithCard
        /// Whether the user picked `copy`; false for the automatic cover.
        let picked: Bool
    }

    /// `binderCover`: the cover of a binder holding `copies` (#172). The user's `pickedUuid` wins while that copy is
    /// still in the binder; a picked copy that left the binder falls back to the automatic cover rather than an empty
    /// one. The automatic cover is the most valuable copy, ranked like the binder's Value sort (the total's `currency`
    /// first, never comparing across currencies), so the cover and the top of the list agree. Without any price it is
    /// the first copy in list order (newest first) that has card art, so the cover shows a picture where it can.
    static func binderCover(
        _ copies: [CopyWithCard], pickedUuid: String?, quotes: [Int64: PriceQuote], currency: String?
    ) -> BinderCover? {
        if let pickedUuid, let picked = copies.first(where: { $0.copy.uuid == pickedUuid }) {
            return BinderCover(copy: picked, picked: true)
        }
        let ranked = sortCopies(copies, sort: .value, quotes: quotes, totalCurrency: currency)
        let auto = ranked.first { quotes[$0.copy.id] != nil }
            ?? ranked.first { $0.card.imageUrl != nil }
            ?? ranked.first
        return auto.map { BinderCover(copy: $0, picked: false) }
    }

    /// `coverChoices`: the choices of the cover picker (#172), one per print in the binder (a second copy of the same
    /// card looks the same), most valuable first like `binderCover`. The copy kept for a print is the picked one if it
    /// is among them, else the first in that order, so the current pick always stays selectable.
    static func coverChoices(
        _ copies: [CopyWithCard], pickedUuid: String?, quotes: [Int64: PriceQuote], currency: String?
    ) -> [CopyWithCard] {
        let ranked = sortCopies(copies, sort: .value, quotes: quotes, totalCurrency: currency)
        let picked = ranked.first { $0.copy.uuid == pickedUuid }
        var seen = Set<CardKey>()
        return ranked.compactMap { choice in
            guard seen.insert(choice.card.key).inserted else { return nil }
            if let picked, picked.card.key == choice.card.key { return picked }
            return choice
        }
    }

    /// `binderNameKey`: how binder names are compared: two that differ only in case or outer spaces read as the same
    /// binder (#221).
    static func binderNameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Cards in a list: the sum of the copies' quantities (`CollectionDetailUiState.cardCount`).
    static func cardCount(_ copies: [CopyWithCard]) -> Int {
        copies.reduce(0) { $0 + $1.copy.quantity }
    }
}
