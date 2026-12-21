// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One way a card was printed, as TCGdex `variants` names it (docs/packs.md, `printings`). `.normal`, `.reverse` and
/// `.holo` are finishes; `.firstEdition` is a print run of one of them; `.wPromo` is the "W" stamped promo.
/// Port of android `model/Printings.kt`. Case order is the Kotlin entry order, which the stored form follows.
public enum Printing: String, Sendable, Codable, Hashable, CaseIterable {
    case normal
    case reverse
    case holo
    case firstEdition
    case wPromo

    /// The key in the pack and the database (`firstEdition`).
    public var key: String { rawValue }

    public var finish: Finish? {
        switch self {
        case .normal: return .normal
        case .reverse: return .reverseHolo
        case .holo: return .holo
        case .firstEdition, .wPromo: return nil
        }
    }

    public static func ofKey(_ key: String) -> Printing? { Printing(rawValue: key) }
}

/// The printings of a card from its language pack (#143). A card without them (nil where a `Printings` is expected)
/// has unknown printings: TCGdex had no answer, or the pack is older than the field. Unknown is never "normal only".
public struct Printings: Sendable, Hashable, Codable, CustomStringConvertible {
    public let values: Set<Printing>

    private init(values: Set<Printing>) { self.values = values }

    /// The card's finish when TCGdex lists exactly one (holo-only rares, ex/V/full arts); nil when there are more.
    public var onlyFinish: Finish? {
        let finishes = values.compactMap(\.finish)
        return finishes.count == 1 ? finishes[0] : nil
    }

    /// The card has a 1st-edition print run, so a scan has to ask which edition the copy is (#145).
    public var hasFirstEdition: Bool { values.contains(.firstEdition) }

    /// The keys in `Printing` order, as the pack and the database store them (`holo,firstEdition`).
    public func keys() -> [String] { Printing.allCases.filter(values.contains).map(\.key) }

    public var description: String { keys().joined(separator: ",") }

    /// Nil for no known printing: keys this app doesn't know are dropped, and nothing left means unknown.
    public static func of<C: Collection>(_ values: C) -> Printings? where C.Element == Printing {
        values.isEmpty ? nil : Printings(values: Set(values))
    }

    public static func ofKeys<C: Collection>(_ keys: C) -> Printings? where C.Element == String {
        of(keys.compactMap(Printing.ofKey))
    }

    /// The stored form (`description`); nil or blank is unknown.
    public static func parse(_ stored: String?) -> Printings? {
        guard let stored, !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ofKeys(stored.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) })
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = Printings.parse(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No known printing: \(text)"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// The finish chips for a card with these printings (#145): the finishes it was printed in first, then the others,
/// each part in `Finish` order. The others stay selectable, since TCGdex has gaps (#108). Unknown printings keep
/// `Finish` order.
public func finishOrder(_ printings: Printings?) -> [Finish] {
    guard let printings else { return Finish.allCases }
    let printed = Set(printings.values.compactMap(\.finish))
    return Finish.allCases.filter(printed.contains) + Finish.allCases.filter { !printed.contains($0) }
}
