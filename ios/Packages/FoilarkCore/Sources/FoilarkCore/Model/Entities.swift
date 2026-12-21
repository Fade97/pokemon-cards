// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/*
 * The local-first schema (ADR 0006) as value types: android `data/db/Entities.kt`, `Wishlist.kt`, `PriceAlerts.kt`,
 * `PriceHistory.kt`. Names stay the Kotlin ones so the GRDB layer (Wave B) can mirror the Room tables 1:1; field
 * names are the Room column names (`Codable` uses them too).
 *
 * - Catalog rows (sets, cards, prices) come from language packs and the price API and are written with upserts.
 *   Catalog rows are never deleted: a card or set that drops out of a pack is marked `retired`.
 * - User rows (copies, collections, wanted cards, alerts) carry a random UUID string next to the local row id, plus
 *   `updatedAt`. The row id is only valid on one device; export/import and sync match rows by uuid and resolve
 *   conflicts by `updatedAt`. Whoever changes a user row sets `updatedAt`.
 */

/// A set, e.g. TCGdex `sv03.5` ("151"). EN/DE/FR/… prints of an international set share one row; JP sets are their
/// own rows with `Region.jp`. `language` is the language of `name`.
public struct CardSetEntity: Sendable, Codable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var series: String
    public var language: String
    public var printedTotal: Int
    public var region: Region
    /// No longer in the language pack. Kept for owned copies.
    public var retired: Bool
    /// The set code printed on the cards (#241): TCGdex's abbreviation (`MEW`, `30C`), for JP sets their id (`SV2a`).
    /// Search finds a set by it. Nil when unknown; several sets can share one.
    public var code: String?

    public init(
        id: String, name: String, series: String, language: String, printedTotal: Int, region: Region,
        retired: Bool = false, code: String? = nil
    ) {
        self.id = id
        self.name = name
        self.series = series
        self.language = language
        self.printedTotal = printedTotal
        self.region = region
        self.retired = retired
        self.code = code
    }
}

/// One card in one language. `id` is the TCGdex card id (e.g. `sv03.5-006`), the same for every language, so the key
/// is (`id`, `language`). `localId` is the number printed on the card (e.g. `006`).
public struct CardEntity: Sendable, Codable, Hashable {
    public var id: String
    public var setId: String
    public var localId: String
    public var name: String
    public var language: String
    public var rarity: String?
    public var energyType: EnergyType?
    public var imageUrl: String?
    /// No longer in the language pack. Kept for owned copies.
    public var retired: Bool
    /// `localId` as search compares it (#124): no leading zeros, upper case (`006` → `6`, `tg05` → `TG05`).
    /// Derived from `localId` when built; pass a new value when you change `localId`.
    public var numberKey: String
    /// How the card was printed, from its language pack (#143); nil is unknown.
    public var printings: Printings?

    public init(
        id: String, setId: String, localId: String, name: String, language: String, rarity: String? = nil,
        energyType: EnergyType? = nil, imageUrl: String? = nil, retired: Bool = false, numberKey: String? = nil,
        printings: Printings? = nil
    ) {
        self.id = id
        self.setId = setId
        self.localId = localId
        self.name = name
        self.language = language
        self.rarity = rarity
        self.energyType = energyType
        self.imageUrl = imageUrl
        self.retired = retired
        self.numberKey = numberKey ?? CardEntity.searchNumberKey(localId)
        self.printings = printings
    }

    /// The search key of a collector number; `SearchTerms` uses it too. `"000"` becomes `""`, as in Kotlin.
    public static func searchNumberKey(_ localId: String) -> String {
        String(localId.drop(while: { $0 == "0" })).uppercased()
    }

    @available(*, deprecated, renamed: "searchNumberKey")
    public static func numberKey(_ localId: String) -> String { searchNumberKey(localId) }

    /// The card's print key: TCGdex id and language.
    public var key: CardKey { CardKey(id: id, language: language) }
}

/// A print: card id and language, the key of `CardEntity` (Kotlin `CardRef` / `cardId to language` pairs).
public struct CardKey: Sendable, Codable, Hashable {
    public var id: String
    public var language: String

    public init(id: String, language: String) {
        self.id = id
        self.language = language
    }
}

/// A physical copy the user owns. Either `condition` (raw card) or `grader` + `grade` (slab) is set.
public struct OwnedCopyEntity: Sendable, Codable, Hashable {
    /// Local row id, only valid on this device; 0 for a copy not stored yet.
    public var id: Int64
    /// Stable id across devices, exports and sync.
    public var uuid: String
    public var cardId: String
    public var cardLanguage: String
    public var quantity: Int
    public var finish: Finish
    public var edition: Edition
    public var condition: Condition?
    public var grader: Grader?
    /// Grade as printed on the slab, e.g. `9.5`.
    public var grade: String?
    /// Price per copy in minor units (cents) of `purchaseCurrency`.
    public var purchasePriceCents: Int64?
    /// ISO 4217 code, e.g. `EUR`.
    public var purchaseCurrency: String?
    public var purchaseDate: LocalDate?
    public var createdAt: Instant
    public var updatedAt: Instant

    public init(
        id: Int64 = 0, uuid: String = newUUID(), cardId: String, cardLanguage: String, quantity: Int = 1,
        finish: Finish = CopyDefaults.finish, edition: Edition = CopyDefaults.edition,
        condition: Condition? = CopyDefaults.condition,
        grader: Grader? = nil, grade: String? = nil, purchasePriceCents: Int64? = nil, purchaseCurrency: String? = nil,
        purchaseDate: LocalDate? = nil, createdAt: Instant, updatedAt: Instant? = nil
    ) {
        self.id = id
        self.uuid = uuid
        self.cardId = cardId
        self.cardLanguage = cardLanguage
        self.quantity = quantity
        self.finish = finish
        self.edition = edition
        self.condition = condition
        self.grader = grader
        self.grade = grade
        self.purchasePriceCents = purchasePriceCents
        self.purchaseCurrency = purchaseCurrency
        self.purchaseDate = purchaseDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    public var cardKey: CardKey { CardKey(id: cardId, language: cardLanguage) }
}

/// A collection. ALL and SET collections are created automatically; `setId` is set only for `CollectionKind.set`.
public struct CollectionEntity: Sendable, Codable, Hashable {
    public var id: Int64
    /// Stable id across devices, exports and sync.
    public var uuid: String
    public var name: String
    public var description: String?
    public var kind: CollectionKind
    public var setId: String?
    public var updatedAt: Instant
    /// The binder cover the user picked (#172): the uuid of a copy in this collection. Nil, or a copy no longer in
    /// it, means the automatic cover, the most valuable card.
    public var coverCopyUuid: String?

    public init(
        id: Int64 = 0, uuid: String = newUUID(), name: String, description: String? = nil, kind: CollectionKind,
        setId: String? = nil, updatedAt: Instant, coverCopyUuid: String? = nil
    ) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.description = description
        self.kind = kind
        self.setId = setId
        self.updatedAt = updatedAt
        self.coverCopyUuid = coverCopyUuid
    }
}

/// Membership of a copy in a custom collection (a binder, a trade pile), by local row ids.
public struct CollectionCopyCrossRef: Sendable, Codable, Hashable {
    public var collectionId: Int64
    public var copyId: Int64

    public init(collectionId: Int64, copyId: Int64) {
        self.collectionId = collectionId
        self.copyId = copyId
    }
}

/// Last known price of one printing of a card from one source, kept for offline use. Prices are per TCGdex card id,
/// not per language: the Cardmarket price guide mixes all languages (DESIGN.md, Prices). Amounts are minor units.
/// Room column names: `trendMinor`, `lowMinor`, `avgMinor`.
public struct CachedPriceEntity: Sendable, Codable, Hashable {
    public var cardId: String
    public var source: PriceSource
    public var variant: PriceVariant
    /// ISO 4217 code: EUR for Cardmarket, USD for TCGplayer.
    public var currency: String
    public var trend: Int64?
    public var low: Int64?
    public var avg: Int64?
    /// When the source published this price (the price guide's date), as opposed to `fetchedAt`.
    public var priceDate: Instant?
    public var fetchedAt: Instant
    /// The market's product id (Cardmarket `idProduct`, TCGplayer `productId`), for the deep link to its offers.
    public var productId: Int64?
    /// This printing's headline price on `weekAgoDate`, a week before the price file was written (#186).
    public var weekAgoMinor: Int64?
    public var weekAgoDate: LocalDate?

    public init(
        cardId: String, source: PriceSource, variant: PriceVariant, currency: String, trend: Int64?, low: Int64?,
        avg: Int64?, priceDate: Instant?, fetchedAt: Instant, productId: Int64? = nil, weekAgoMinor: Int64? = nil,
        weekAgoDate: LocalDate? = nil
    ) {
        self.cardId = cardId
        self.source = source
        self.variant = variant
        self.currency = currency
        self.trend = trend
        self.low = low
        self.avg = avg
        self.priceDate = priceDate
        self.fetchedAt = fetchedAt
        self.productId = productId
        self.weekAgoMinor = weekAgoMinor
        self.weekAgoDate = weekAgoDate
    }

    enum CodingKeys: String, CodingKey {
        case cardId, source, variant, currency, priceDate, fetchedAt, productId, weekAgoMinor, weekAgoDate
        case trend = "trendMinor"
        case low = "lowMinor"
        case avg = "avgMinor"
    }
}

/// A card the user wants (#134): one print on the wishlist. It is not a copy, so it adds nothing to owned counts,
/// set completion or the collection's value. Once the user owns a copy of that print the entry counts as found
/// (`WantedWithCard.found`) instead of being deleted.
public struct WantedCardEntity: Sendable, Codable, Hashable {
    public var id: Int64
    public var uuid: String
    public var cardId: String
    public var cardLanguage: String
    public var createdAt: Instant
    public var updatedAt: Instant

    public init(
        id: Int64 = 0, uuid: String = newUUID(), cardId: String, cardLanguage: String, createdAt: Instant,
        updatedAt: Instant? = nil
    ) {
        self.id = id
        self.uuid = uuid
        self.cardId = cardId
        self.cardLanguage = cardLanguage
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    public var cardKey: CardKey { CardKey(id: cardId, language: cardLanguage) }
}

/// One month of daily prices of one printing of a card from one market (Pro price history, #17). `days` and
/// `amounts` hold the month's series packed as text; decoded by `PriceHistoryCodec`.
public struct PriceHistoryEntity: Sendable, Codable, Hashable {
    public var cardId: String
    public var source: PriceSource
    public var variant: PriceVariant
    /// Calendar month in UTC, `YYYY-MM`.
    public var month: String
    /// Days of the month with a price snapshot, ascending and comma-separated: `17,18,19`.
    public var days: String
    /// Minor units per day of `days`, comma-separated; empty where the market had no price: `120,,125`.
    public var amounts: String

    public init(cardId: String, source: PriceSource, variant: PriceVariant, month: String, days: String, amounts: String) {
        self.cardId = cardId
        self.source = source
        self.variant = variant
        self.month = month
        self.days = days
        self.amounts = amounts
    }
}

/// A Pro price alert (#76) as stored: notify once when the price of one printing of a card on one market crosses a
/// threshold. Keyed by uuid. The rule logic (`PriceAlertRules`) sees `PriceAlert`; both have the same fields.
public struct PriceAlertEntity: Sendable, Codable, Hashable {
    public var uuid: String
    /// TCGdex card id, as in `cached_prices`.
    public var cardId: String
    /// The print the alert was set on; the notification names it and opens it. Prices don't depend on it.
    public var cardLanguage: String
    public var source: PriceSource
    /// The market's printing whose headline price is watched (Cardmarket trend, TCGplayer market).
    public var variant: PriceVariant
    public var direction: AlertDirection
    public var thresholdMinor: Int64
    /// ISO 4217 code of `thresholdMinor`: the market's currency.
    public var currency: String
    public var createdAt: Instant
    /// When the alert last fired; nil if it never did.
    public var triggeredAt: Instant?
    /// False after it fired, until the price is back on the other side of the threshold.
    public var armed: Bool

    public init(
        uuid: String, cardId: String, cardLanguage: String, source: PriceSource, variant: PriceVariant,
        direction: AlertDirection, thresholdMinor: Int64, currency: String, createdAt: Instant, triggeredAt: Instant?,
        armed: Bool
    ) {
        self.uuid = uuid
        self.cardId = cardId
        self.cardLanguage = cardLanguage
        self.source = source
        self.variant = variant
        self.direction = direction
        self.thresholdMinor = thresholdMinor
        self.currency = currency
        self.createdAt = createdAt
        self.triggeredAt = triggeredAt
        self.armed = armed
    }
}

/// A new random user-row id, lower-case like Java's `UUID.randomUUID().toString()`.
public func newUUID() -> String { UUID().uuidString.lowercased() }

/// Java `UUID.fromString(s).toString()`: the canonical lower-case form, nil for anything that isn't a UUID.
public func canonicalUUID(_ text: String) -> String? { UUID(uuidString: text)?.uuidString.lowercased() }
