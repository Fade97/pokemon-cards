// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `model/CardEnums.kt`. Raw values are the Kotlin enum names: Room and the backup store enums by
// name, so they must match exactly.

/// Where a set was printed. JP sets are their own set collections; international prints share one (DESIGN.md).
public enum Region: String, Sendable, Codable, Hashable, CaseIterable {
    case international = "INTERNATIONAL"
    case jp = "JP"
}

/// Colour key of a card. Trainer cards have no energy type but get their own data colour.
public enum EnergyType: String, Sendable, Codable, Hashable, CaseIterable {
    case grass = "GRASS"
    case fire = "FIRE"
    case water = "WATER"
    case lightning = "LIGHTNING"
    case psychic = "PSYCHIC"
    case fighting = "FIGHTING"
    case darkness = "DARKNESS"
    case metal = "METAL"
    case dragon = "DRAGON"
    case colorless = "COLORLESS"
    case trainer = "TRAINER"
}

/// Surface finish of an owned copy. Normal and reverse holo can't be told apart reliably from a photo, so it stays
/// editable. `.other` covers finishes without their own price (cosmos, cracked ice, …).
public enum Finish: String, Sendable, Codable, Hashable, CaseIterable {
    case normal = "NORMAL"
    case holo = "HOLO"
    case reverseHolo = "REVERSE_HOLO"
    case other = "OTHER"
}

/// Print run of an owned copy, independent of `Finish`: a 1st-edition holo is `.firstEdition` + `Finish.holo`.
/// `.shadowless` is the unlimited Base Set run without the drop shadow; 1st-edition Base Set cards are shadowless too
/// but count as `.firstEdition`.
public enum Edition: String, Sendable, Codable, Hashable, CaseIterable {
    case unlimited = "UNLIMITED"
    case firstEdition = "FIRST_EDITION"
    case shadowless = "SHADOWLESS"
}

/// Raw-card condition. A graded copy has a `Grader` and grade instead.
public enum Condition: String, Sendable, Codable, Hashable, CaseIterable {
    case nearMint = "NEAR_MINT"
    case lightlyPlayed = "LIGHTLY_PLAYED"
    case moderatelyPlayed = "MODERATELY_PLAYED"
    case heavilyPlayed = "HEAVILY_PLAYED"
    case poor = "POOR"
}

public enum Grader: String, Sendable, Codable, Hashable, CaseIterable {
    case psa = "PSA"
    case cgc = "CGC"
    case bgs = "BGS"
    case other = "OTHER"
}

public enum CollectionKind: String, Sendable, Codable, Hashable, CaseIterable {
    case all = "ALL"
    case set = "SET"
    case custom = "CUSTOM"
}

/// A price market. Kept under its Kotlin name; the platform contract that fetches prices is `PriceAPI`.
public enum PriceSource: String, Sendable, Codable, Hashable, CaseIterable {
    case cardmarket = "CARDMARKET"
    case tcgplayer = "TCGPLAYER"
}

/// Direction of a Pro price alert (#76). Android: `data/alerts/PriceAlerts.kt`.
public enum AlertDirection: String, Sendable, Codable, Hashable, CaseIterable {
    /// Fires when the price reaches the threshold or goes above it.
    case above = "ABOVE"
    /// Fires when the price falls to the threshold or below it.
    case below = "BELOW"
}

extension RawRepresentable where RawValue == String {
    /// The Kotlin `valueOf(name)`: nil for an unknown name.
    static func named(_ name: String) -> Self? { Self(rawValue: name) }
}
