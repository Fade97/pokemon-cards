// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

extension CollectionDetail {
    /// The texts of the collection detail and the wishlist that are built, not just looked up.
    enum Labels {
        /// "3 copies" (`collections_cards_count`, by the sum of the quantities).
        static func cardsCount(_ copies: Int) -> String {
            PriceLabels.plural("collections_cards_count", copies)
        }

        /// The value's source above the amount (`PriceSource.label()`): the market and what its price is.
        static func valueLabel(_ value: CollectionValue?) -> String? {
            value.map { PriceLabels.market($0.source) }
        }

        /// "3 of 5 copies priced in EUR": only for a value that has a price and leaves copies out (#161).
        static func valueCoverage(_ value: CollectionValue?) -> String? {
            guard let value, value.unpricedCopies > 0, value.amountMinor > 0 else { return nil }
            return PriceLabels.plural("collections_value_coverage", value.pricedCopies, value.totalCopies, value.currency)
        }

        /// The amount of the summary: the sum, or "No prices yet" (only real values are shown).
        static func valueAmount(_ value: CollectionValue?) -> String? {
            guard let value, value.amountMinor > 0 else { return nil }
            return Money.format(value.amountMinor, currency: value.currency)
        }

        /// `languageName` of Android's `CopyLabels.kt`.
        static func languageName(_ code: String) -> String { SearchLabels.languageName(code) }

        /// The second line of a wanted row: "151, English, You own it now" (`WantedRow`).
        static func wantedDetails(_ entry: WantedWithCard) -> String {
            [
                entry.set.name,
                languageName(entry.card.language),
                entry.found ? PriceLabels.string("wishlist_found") : nil,
            ]
            .compactMap { $0 }
            .joined(separator: ", ")
        }

        /// "Remove Charizard from the wishlist": what VoiceOver says for the short "Remove".
        static func wantedRemoveDescription(_ entry: WantedWithCard) -> String {
            PriceLabels.format("wishlist_remove_description", entry.card.name)
        }
    }
}
