// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The printing a cached price belongs to. Both markets price one product per card and split it by printing
/// (backend `prices.ts`): Cardmarket into its normal and foil (`-holo`) fields, TCGplayer into sub-types.
/// Port of android `model/PriceVariant.kt`.
public enum PriceVariant: String, Sendable, Codable, Hashable, CaseIterable {
    case normal = "NORMAL"
    case holo = "HOLO"
    case reverseHolo = "REVERSE_HOLO"
    case firstEdition = "FIRST_EDITION"
    case firstEditionHolo = "FIRST_EDITION_HOLO"

    /// TCGplayer `subTypeName` → printing; nil for sub-types the app doesn't price.
    public static func fromTcgplayerSubType(_ subType: String) -> PriceVariant? {
        switch subType {
        case "Normal", "Unlimited": return .normal
        case "Holofoil", "Unlimited Holofoil": return .holo
        case "Reverse Holofoil": return .reverseHolo
        case "1st Edition", "1st Edition Normal": return .firstEdition
        case "1st Edition Holofoil": return .firstEditionHolo
        default: return nil
        }
    }

    /// The single mapping from an owned copy to the cached prices that may value it, best match first.
    ///
    /// - Cardmarket's guide has one product per card: its normal fields price the card as printed (a holo rare is a
    ///   holo), its `-holo` fields the foil, which is reverse holo for Pokémon. Prices are stored as `.normal` and
    ///   `.reverseHolo`. The guide does not split editions, so 1st-edition and shadowless copies get no Cardmarket
    ///   price rather than the much lower unlimited one.
    /// - TCGplayer splits by printing. A card that exists only as holo has no "Normal" price (and the other way
    ///   round), and the default finish after a scan is a guess, so `.normal` and `.holo` fall back to each other.
    ///   Shadowless cards are a separate TCGplayer product the mapping doesn't know, so they get no price.
    public static func candidates(_ source: PriceSource, _ finish: Finish, _ edition: Edition) -> [PriceVariant] {
        switch source {
        case .cardmarket:
            if edition != .unlimited { return [] }
            return finish == .reverseHolo ? [.reverseHolo] : [.normal]
        case .tcgplayer:
            switch edition {
            case .shadowless: return []
            case .firstEdition:
                switch finish {
                case .holo: return [.firstEditionHolo]
                case .reverseHolo: return [] // never printed
                default: return [.firstEdition, .firstEditionHolo]
                }
            case .unlimited:
                switch finish {
                case .holo: return [.holo, .normal]
                case .reverseHolo: return [.reverseHolo]
                default: return [.normal, .holo]
                }
            }
        }
    }
}
