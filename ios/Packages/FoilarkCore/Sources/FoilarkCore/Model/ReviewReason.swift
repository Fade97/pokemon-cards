// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Why a scan went to the review queue instead of straight into the collection. Stored by name.
/// Port of android `model/ReviewReason.kt`.
public enum ReviewReason: String, Sendable, Codable, Hashable, CaseIterable {
    /// The collector number could not be read, so the picture alone decided.
    case numberNotRead = "NUMBER_NOT_READ"
    /// The number was read but no close candidate carries it.
    case numberDiffers = "NUMBER_DIFFERS"
    /// Two candidates with the read number are about as similar, typically the same card in two languages.
    case similarCards = "SIMILAR_CARDS"
    /// The card is clear, but the set has prints that a photo can't tell apart (e.g. 1st edition).
    case checkVariant = "CHECK_VARIANT"
}

/// Sets with 1st-edition prints, by TCGdex set id: Base Set, Jungle, Fossil, Team Rocket, both Gym sets and the four
/// Neo sets. Only the fallback for cards with unknown printings (a pack from before #143, or no TCGdex answer).
private let firstEditionSets: Set<String> = ["base1", "base2", "base3", "base5", "gym1", "gym2", "neo1", "neo2", "neo3", "neo4"]

/// Whether a scan of a card has to ask for the variant before it is added: when the card has a 1st-edition printing
/// (#145), or, with unknown printings, when its set had 1st-edition prints.
public func needsVariantCheck(setId: String, printings: Printings?) -> Bool {
    printings?.hasFirstEdition ?? firstEditionSets.contains(setId.lowercased())
}
