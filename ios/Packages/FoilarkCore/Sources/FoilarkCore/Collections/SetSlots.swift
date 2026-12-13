// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Port of android `data/collections/SetSlots.kt` and the pure parts of `CollectionRepository.kt` (`SetDetail`).

/// One numbered slot of a set grid (ADR 0010): filled when the user owns that number in one of the filtered
/// languages. `card` is the print to show and open, nil when neither the catalog nor a copy knows the card yet.
public struct SetSlot: Sendable, Hashable {
    /// The number as printed, from the catalog or a copy; `"24"` for a slot only known from the printed total.
    public var localId: String
    public var card: CardEntity?
    public var owned: Bool
    /// Sum of quantities of the owned copies in the filtered languages.
    public var copies: Int
    /// Uuids of those copies, newest first, to find the user's own photo of the card.
    public var copyUuids: [String]
    /// The number is printed, but only in languages outside the filter: the slot shows no other language's card in
    /// its place, so "Open card" and the missing list never lead to a print that would not fill it (#250).
    public var otherLanguagesOnly: Bool

    public init(localId: String, card: CardEntity?, owned: Bool, copies: Int, copyUuids: [String] = [], otherLanguagesOnly: Bool = false) {
        self.localId = localId
        self.card = card
        self.owned = owned
        self.copies = copies
        self.copyUuids = copyUuids
        self.otherLanguagesOnly = otherLanguagesOnly
    }

    public var energyType: EnergyType? { card?.energyType }
}

/// Builds the slot grid of a set: one slot per number from 1 to `printedTotal`, then the numbers the catalog or the
/// copies know beyond that (secret rares like 180/165, or ids like `TG05`), in print order.
///
/// EN/DE/FR prints of the same number share a slot, so `languages` (nil = all) decides which copies fill it and which
/// print it shows: an owned print first, then a catalog print in a filtered language; none from another language.
/// The most numbered slots a grid builds from a printed total (`BackupLimits.maxPrintedTotal`).
public let maxSetSlots = BackupLimits.maxPrintedTotal

public func buildSetSlots(printedTotal: Int, catalogCards: [CardEntity], copies: [CopyWithCard], languages: Set<String>?) -> [SetSlot] {
    func inFilter(_ language: String) -> Bool { languages?.contains(language) ?? true }

    let ownedCopies = copies.filter { inFilter($0.card.language) }
    var seen = Set<CardKey>()
    let prints = (catalogCards + copies.map(\.card)).filter { seen.insert($0.key).inserted }
    let printsByNumber = groupedInOrder(prints) { slotNumberKey($0.localId) }
    let copiesByNumber = groupedInOrder(ownedCopies) { slotNumberKey($0.card.localId) }

    var keys: [String] = []
    var keySet = Set<String>()
    // A damaged catalog or backup row must not build millions of slots; no real set prints more than a few hundred.
    let slotTotal = min(printedTotal, maxSetSlots)
    if slotTotal >= 1 {
        for n in 1...slotTotal where keySet.insert(String(n)).inserted { keys.append(String(n)) }
    }
    for key in Set(printsByNumber.keys).union(copiesByNumber.keys).sorted(by: printOrderLess) where keySet.insert(key).inserted {
        keys.append(key)
    }

    return keys.map { key in
        let owned = copiesByNumber[key] ?? []
        let candidates = printsByNumber[key] ?? []
        let card = owned.first?.card ?? candidates.first { inFilter($0.language) }
        return SetSlot(
            localId: card?.localId ?? candidates.first?.localId ?? key,
            card: card,
            owned: !owned.isEmpty,
            copies: owned.saturatingSum(\.copy.quantity),
            copyUuids: owned.map(\.copy.uuid),
            otherLanguagesOnly: card == nil && !candidates.isEmpty
        )
    }
}

/// Base-set completion (#132): `base` owned numbers from 1 to `printedTotal`, shown as `base/printedTotal`, and
/// `secret` owned slots outside that range, shown apart as "+N secret". So the count never reads 170/165 and the
/// bar never passes 100 %.
public struct SetProgress: Sendable, Hashable {
    public var base: Int
    public var printedTotal: Int
    public var secret: Int

    public init(base: Int, printedTotal: Int, secret: Int) {
        self.base = base
        self.printedTotal = printedTotal
        self.secret = secret
    }

    /// Share of the base set, 0 to 1.
    public var fraction: Float { printedTotal > 0 ? min(max(Float(base) / Float(printedTotal), 0), 1) : 0 }
}

/// `SetProgress` from owned slot keys (number keys, so `006` and `6` count once).
public func setProgress<C: Collection>(_ ownedKeys: C, printedTotal: Int) -> SetProgress where C.Element == String {
    let keys = Set(ownedKeys.map(slotNumberKey))
    let base = keys.filter { isBaseNumber($0, printedTotal) }.count
    return SetProgress(base: base, printedTotal: printedTotal, secret: keys.count - base)
}

/// The slots still missing, split like `SetProgress` (#161): `base` numbers of the printed total and `secret` slots
/// beyond it.
public struct SetMissing: Sendable, Hashable {
    public var base: Int
    public var secret: Int

    public init(base: Int, secret: Int) {
        self.base = base
        self.secret = secret
    }

    public var total: Int { base + secret }
}

/// `SetMissing` of a slot grid from `buildSetSlots`.
public func setMissing(_ slots: [SetSlot], printedTotal: Int) -> SetMissing {
    let keys = Set(slots.filter { !$0.owned }.map { slotNumberKey($0.localId) })
    let base = keys.filter { isBaseNumber($0, printedTotal) }.count
    return SetMissing(base: base, secret: keys.count - base)
}

/// A set with the slots of its grid, filtered by language.
public struct SetDetail: Sendable, Hashable {
    public var set: CardSetEntity
    /// Languages the set has prints or copies in, for the language chips.
    public var languages: [String]
    public var slots: [SetSlot]
    public var copies: [CopyWithCard]

    public init(set: CardSetEntity, languages: [String], slots: [SetSlot], copies: [CopyWithCard]) {
        self.set = set
        self.languages = languages
        self.slots = slots
        self.copies = copies
    }

    /// The detail as `CollectionRepository.observeSetDetail` builds it from the set, its catalog cards and the copies.
    public init(set: CardSetEntity, catalogCards: [CardEntity], copies: [CopyWithCard], languages filter: Set<String>?) {
        self.init(
            set: set,
            languages: Array(Set(catalogCards.map(\.language) + copies.map(\.card.language))).sorted(),
            slots: buildSetSlots(printedTotal: set.printedTotal, catalogCards: catalogCards, copies: copies, languages: filter),
            copies: copies
        )
    }

    /// Every owned slot, secret rares included: what the Owned filter lists.
    public var ownedNumbers: Int { slots.filter(\.owned).count }

    /// The header's count and bar: owned base numbers of the printed total, secret rares apart (#132).
    public var progress: SetProgress { setProgress(slots.filter(\.owned).map(\.localId), printedTotal: set.printedTotal) }

    /// What the Missing filter lists, split the same way: base numbers missing and secret rares missing (#161).
    public var missing: SetMissing { setMissing(slots, printedTotal: set.printedTotal) }
}

/// Whether a slot key is one of the numbers 1 to `printedTotal` rather than a secret rare.
private func isBaseNumber(_ key: String, _ printedTotal: Int) -> Bool {
    guard let n = Int(key) else { return false }
    return n >= 1 && n <= printedTotal
}

/// The slot key of the set grid: `"006"` and `"6"` are the same slot; non-numeric ids (`TG05`) stay as they are, case
/// included. Kotlin `collections.numberKey`; differs from `recognitionNumberKey(_:)` and `CardEntity.searchNumberKey`.
public func slotNumberKey(_ localId: String) -> String {
    guard !localId.isEmpty, localId.allSatisfy(\.isASCIIDigit) else { return localId }
    let trimmed = localId.drop(while: { $0 == "0" })
    return trimmed.isEmpty ? "0" : String(trimmed)
}

/// Numeric ids by value first, then the rest alphabetically, as sets list them (Kotlin `PrintOrder`).
public func printOrderLess(_ a: String, _ b: String) -> Bool {
    switch (Int(a), Int(b)) {
    case let (na?, nb?): return na < nb
    case (.some, nil): return true
    case (nil, .some): return false
    default: return a.utf16.lexicographicallyPrecedes(b.utf16) // Kotlin String.compareTo: UTF-16 code units
    }
}

/// Kotlin `groupBy`: groups keep the elements' order.
func groupedInOrder<T, K: Hashable>(_ items: [T], by key: (T) -> K) -> [K: [T]] {
    var out: [K: [T]] = [:]
    for item in items { out[key(item), default: []].append(item) }
    return out
}
