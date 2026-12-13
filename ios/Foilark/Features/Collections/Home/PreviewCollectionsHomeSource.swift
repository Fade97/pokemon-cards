// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// A Collections home over sample data for SwiftUI previews, the screenshot tests and view model tests: the Android
/// shot's collection (`design/screenshots/pearl-101/*collections*`), twelve copies in "151" (English and German),
/// "Surging Sparks" and the Japanese "ポケモンカード151", a trade binder and two wanted cards. Prices are TCGplayer's
/// for the English cards and Cardmarket's for all, dated Nov 17, 2026, with week-ago prices for the free trend.
struct PreviewCollectionsHomeSource: CollectionsHomeSource {
    var copies: [CopyWithCard] = PreviewCollectionsHomeSource.sampleCopies
    var collections: [CollectionSummary] = PreviewCollectionsHomeSource.sampleCollections
    var members: [Int64: Set<Int64>] = PreviewCollectionsHomeSource.sampleMembers
    var wishlist: [WantedWithCard] = PreviewCollectionsHomeSource.sampleWishlist
    var prices: [String: [CachedPriceEntity]] = PreviewCollectionsHomeSource.samplePrices
    var history: [String: [PriceHistoryEntity]] = [:]
    var todayUTC = LocalDate(year: 2026, month: 11, day: 20)!

    /// Nothing owned yet: the first-use state, with the wishlist row.
    static var empty: PreviewCollectionsHomeSource {
        PreviewCollectionsHomeSource(copies: [], collections: [], members: [:], wishlist: [], prices: [:])
    }

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> { .stayingHome(copies) }
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { .stayingHome(collections) }
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { .stayingHome(members) }
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { .stayingHome(wishlist) }
    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]> { .stayingHome(prices) }
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> { .stayingHome([]) }
    func today() -> LocalDate { todayUTC }
    func observeHistory(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]> { .stayingHome(history) }
    func refreshHistory(cardIds: Set<String>, from: LocalDate) async {}
    func refreshPrices(cardIds: Set<String>) async {}
    func createCollection(name: String, description: String?) async throws {}
    func removeFromWishlist(_ print: CardKey) async throws {}

    // MARK: Sample data

    static let set151 = CardSetEntity(
        id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international
    )
    static let setSparks = CardSetEntity(
        id: "sv08", name: "Surging Sparks", series: "Scarlet & Violet", language: "en", printedTotal: 191,
        region: .international
    )
    static let setJapan151 = CardSetEntity(
        id: "SV2a", name: "ポケモンカード151", series: "スカーレット&バイオレット", language: "ja", printedTotal: 165, region: .jp
    )

    private static func card(_ set: CardSetEntity, _ number: String, _ name: String, _ language: String) -> CardEntity {
        let id = "\(set.id)-\(number)"
        let folder = set.region == .jp ? "ja/SV/\(set.id)" : "\(language)/sv/\(set.id)"
        return CardEntity(
            id: id, setId: set.id, localId: number, name: name, language: language,
            imageUrl: "https://assets.tcgdex.net/\(folder)/\(number)"
        )
    }

    /// Nov 2026, day `day` at noon UTC: the copies were added last month, so the November recap waits on the home.
    private static func added(_ day: Int) -> Instant {
        LocalDate(year: 2026, month: 11, day: day)!.startOfDayUTC.plus(hours: 12)
    }

    private static func copy(
        _ id: Int64, _ set: CardSetEntity, _ number: String, _ name: String, _ language: String, day: Int,
        finish: Finish = .normal
    ) -> CopyWithCard {
        let card = card(set, number, name, language)
        return CopyWithCard(
            copy: OwnedCopyEntity(
                id: id, uuid: "copy-\(id)", cardId: card.id, cardLanguage: language, finish: finish, createdAt: added(day)
            ),
            card: card,
            set: set
        )
    }

    /// Newest first, as `observeAllCopies` lists them.
    static let sampleCopies: [CopyWithCard] = [
        copy(12, set151, "025", "Pikachu", "en", day: 16, finish: .reverseHolo),
        copy(11, set151, "151", "Mew ex", "en", day: 15, finish: .holo),
        copy(10, set151, "009", "Blastoise ex", "en", day: 14, finish: .holo),
        copy(9, setSparks, "057", "Pikachu ex", "en", day: 13, finish: .holo),
        copy(8, set151, "003", "Venusaur ex", "en", day: 12, finish: .holo),
        copy(7, set151, "006", "Glurak-ex", "de", day: 11, finish: .holo),
        copy(6, setJapan151, "025", "ピカチュウ", "ja", day: 10),
        copy(5, set151, "004", "Charmander", "en", day: 9),
        copy(4, set151, "001", "Bisasam", "de", day: 8),
        copy(3, set151, "001", "Bulbasaur", "en", day: 7),
        copy(2, set151, "004", "Glumanda", "de", day: 6),
        copy(1, set151, "025", "Pikachu", "de", day: 5),
    ]

    static let sampleCollections: [CollectionSummary] = [
        CollectionSummary(id: 1, name: "Trade binder", description: nil, kind: .custom, cards: 2),
        CollectionSummary(id: 2, name: "Fire binder", description: "Charmander line and friends", kind: .custom, cards: 1),
    ]

    static let sampleMembers: [Int64: Set<Int64>] = [1: [12, 7], 2: [5]]

    static let sampleWishlist: [WantedWithCard] = [
        WantedWithCard(
            wanted: WantedCardEntity(id: 2, cardId: "sv03.5-150", cardLanguage: "en", createdAt: added(18)),
            card: card(set151, "150", "Mewtwo", "en"), set: set151, owned: 0
        ),
        WantedWithCard(
            wanted: WantedCardEntity(id: 1, cardId: "sv08-238", cardLanguage: "en", createdAt: added(17)),
            card: card(setSparks, "238", "Pikachu ex", "en"), set: setSparks, owned: 0
        ),
    ]

    private static let priceDay = LocalDate(year: 2026, month: 11, day: 17)!

    private static func price(
        _ cardId: String, _ source: PriceSource, _ variant: PriceVariant, _ minor: Int64, weekAgo: Int64? = nil
    ) -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: cardId, source: source, variant: variant, currency: source.currency, trend: minor, low: nil, avg: nil,
            priceDate: priceDay.startOfDayUTC, fetchedAt: priceDay.startOfDayUTC.plus(hours: 6),
            weekAgoMinor: weekAgo, weekAgoDate: weekAgo.map { _ in priceDay.minus(days: 7) }
        )
    }

    static let samplePrices: [String: [CachedPriceEntity]] = {
        let rows: [CachedPriceEntity] = [
            price("sv03.5-025", .tcgplayer, .reverseHolo, 67, weekAgo: 60),
            price("sv03.5-025", .cardmarket, .normal, 35),
            price("sv03.5-025", .cardmarket, .reverseHolo, 45),
            price("sv03.5-151", .tcgplayer, .holo, 650, weekAgo: 610),
            price("sv03.5-151", .cardmarket, .normal, 520),
            price("sv03.5-009", .tcgplayer, .holo, 420, weekAgo: 455),
            price("sv03.5-009", .cardmarket, .normal, 380),
            price("sv03.5-003", .tcgplayer, .holo, 310, weekAgo: 300),
            price("sv03.5-003", .cardmarket, .normal, 290),
            price("sv03.5-006", .cardmarket, .normal, 787),
            price("sv03.5-004", .tcgplayer, .normal, 50, weekAgo: 50),
            price("sv03.5-004", .cardmarket, .normal, 40),
            price("sv03.5-001", .tcgplayer, .normal, 28, weekAgo: 30),
            price("sv03.5-001", .cardmarket, .normal, 22),
            price("sv08-057", .tcgplayer, .holo, 425, weekAgo: 400),
            price("sv08-057", .cardmarket, .normal, 390),
        ]
        return Dictionary(grouping: rows, by: \.cardId)
    }()
}
