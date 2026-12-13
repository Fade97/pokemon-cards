// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

// Joined read models: android `data/db/QueryResults.kt` and `WantedWithCard` from `Wishlist.kt`.

/// A card found by search (#99), with its set's name and size and how many copies the user owns of this print.
public struct CardSearchHit: Sendable, Hashable {
    public var card: CardEntity
    public var setName: String?
    public var printedTotal: Int?
    public var owned: Int

    public init(card: CardEntity, setName: String?, printedTotal: Int?, owned: Int) {
        self.card = card
        self.setName = setName
        self.printedTotal = printedTotal
        self.owned = owned
    }
}

/// One collector number of a set, as owned (#163): a set slot, before `numberKey`-style merging.
public struct SetNumber: Sendable, Hashable {
    public var setId: String
    public var localId: String

    public init(setId: String, localId: String) {
        self.setId = setId
        self.localId = localId
    }
}

/// An owned copy together with its card and set, for lists of copies.
public struct CopyWithCard: Sendable, Hashable {
    public var copy: OwnedCopyEntity
    public var card: CardEntity
    public var set: CardSetEntity

    public init(copy: OwnedCopyEntity, card: CardEntity, set: CardSetEntity) {
        self.copy = copy
        self.card = card
        self.set = set
    }
}

/// Completion of one set: how many distinct collector numbers the user owns, against the printed total. Secret rares
/// numbered above the printed total count too, so `ownedNumbers` can exceed `printedTotal`.
public struct SetCompletion: Sendable, Hashable {
    public var setId: String
    public var name: String
    public var region: Region
    public var printedTotal: Int
    public var ownedNumbers: Int
    /// Sum of quantities of all copies in the set.
    public var copies: Int

    public init(setId: String, name: String, region: Region, printedTotal: Int, ownedNumbers: Int, copies: Int) {
        self.setId = setId
        self.name = name
        self.region = region
        self.printedTotal = printedTotal
        self.ownedNumbers = ownedNumbers
        self.copies = copies
    }
}

/// A collection with the number of cards in it (sum of quantities) and the cover the user picked, if any (#172).
public struct CollectionSummary: Sendable, Hashable {
    public var id: Int64
    public var name: String
    public var description: String?
    public var kind: CollectionKind
    public var cards: Int
    public var coverCopyUuid: String?

    public init(id: Int64, name: String, description: String?, kind: CollectionKind, cards: Int, coverCopyUuid: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.kind = kind
        self.cards = cards
        self.coverCopyUuid = coverCopyUuid
    }
}

/// One copy's membership in a named custom collection.
public struct CopyMembership: Sendable, Hashable {
    public var copyId: Int64
    public var name: String

    public init(copyId: Int64, name: String) {
        self.copyId = copyId
        self.name = name
    }
}

/// When a card's cached prices were fetched.
public struct PriceAge: Sendable, Hashable {
    public var cardId: String
    public var fetchedAt: Instant

    public init(cardId: String, fetchedAt: Instant) {
        self.cardId = cardId
        self.fetchedAt = fetchedAt
    }
}

/// A custom-collection membership by uuids, for export and import.
public struct MembershipUuids: Sendable, Hashable {
    public var collectionUuid: String
    public var copyUuid: String

    public init(collectionUuid: String, copyUuid: String) {
        self.collectionUuid = collectionUuid
        self.copyUuid = copyUuid
    }
}

/// A wishlist entry with its card and set, and how many copies of that print the user owns now.
public struct WantedWithCard: Sendable, Hashable {
    public var wanted: WantedCardEntity
    public var card: CardEntity
    public var set: CardSetEntity
    public var owned: Int

    public init(wanted: WantedCardEntity, card: CardEntity, set: CardSetEntity, owned: Int) {
        self.wanted = wanted
        self.card = card
        self.set = set
        self.owned = owned
    }

    /// The user has a copy of it now: it stays listed until removed, but no longer counts as wanted.
    public var found: Bool { owned > 0 }
}
