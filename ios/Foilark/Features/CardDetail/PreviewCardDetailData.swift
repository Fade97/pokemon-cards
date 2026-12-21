// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// A card detail store in memory for SwiftUI previews, the screenshot tests and the view model tests. Writes change
/// what the streams emit, so the screen follows them as it follows the database.
final class PreviewCardDetailStore: CardDetailStore, @unchecked Sendable {
    let prints: PreviewSubject<[CardEntity]>
    let copies: PreviewSubject<[CopyWithCard]>
    let sets: [String: CardSetEntity]
    let collections: PreviewSubject<[CollectionSummary]>
    let collectionCopyIds: PreviewSubject<[Int64: Set<Int64>]>
    let wishlist: PreviewSubject<Set<CardKey>>
    private let lock = NSLock()
    private var nextId: Int64 = 100

    init(
        prints: [CardEntity],
        copies: [CopyWithCard] = [],
        sets: [CardSetEntity],
        collections: [CollectionSummary] = [],
        collectionCopyIds: [Int64: Set<Int64>] = [:],
        wishlist: Set<CardKey> = []
    ) {
        self.prints = PreviewSubject(prints)
        self.copies = PreviewSubject(copies)
        self.sets = Dictionary(uniqueKeysWithValues: sets.map { ($0.id, $0) })
        self.collections = PreviewSubject(collections)
        self.collectionCopyIds = PreviewSubject(collectionCopyIds)
        self.wishlist = PreviewSubject(wishlist)
    }

    func observeCardDetail(cardId: String, language: String) -> AsyncStream<CardDetail?> {
        let copiesStream = copies.stream()
        let prints = prints.value.filter { $0.id == cardId }
        let sets = sets
        return AsyncStream { continuation in
            let task = Task {
                for await all in copiesStream {
                    let copies = all.filter { $0.copy.cardId == cardId }
                    continuation.yield(CardDetail.resolve(language: language, prints: prints, copies: copies) { sets[$0] })
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { collections.stream() }

    func observeMemberships() -> AsyncStream<[Int64: [String]]> {
        let source = collectionCopyIds.stream()
        let names = Dictionary(uniqueKeysWithValues: collections.value.map { ($0.id, $0.name) })
        return AsyncStream { continuation in
            let task = Task {
                for await byCollection in source {
                    var memberships: [Int64: [String]] = [:]
                    for (collection, copyIds) in byCollection.sorted(by: { $0.key < $1.key }) {
                        guard let name = names[collection] else { continue }
                        for copy in copyIds { memberships[copy, default: []].append(name) }
                    }
                    continuation.yield(memberships)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { collectionCopyIds.stream() }

    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> {
        let source = wishlist.stream()
        return AsyncStream { continuation in
            let task = Task {
                for await wanted in source { continuation.yield(wanted.contains(print)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func addToWishlist(_ print: CardKey) async throws { wishlist.update { $0.insert(print) } }
    func removeFromWishlist(_ print: CardKey) async throws { wishlist.update { $0.remove(print) } }

    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64 {
        var saved = copy
        if saved.id == 0 {
            saved.id = lock.withLock {
                nextId += 1
                return nextId
            }
        }
        let card = prints.value.first { $0.id == saved.cardId && $0.language == saved.cardLanguage }
            ?? copies.value.first { $0.copy.cardId == saved.cardId }?.card
        guard let card, let set = sets[card.setId] else { return saved.id }
        let item = CopyWithCard(copy: saved, card: card, set: set)
        copies.update { list in
            if let index = list.firstIndex(where: { $0.copy.id == saved.id }) { list[index] = item } else { list.insert(item, at: 0) }
        }
        collectionCopyIds.update { byCollection in
            for key in Array(byCollection.keys) { byCollection[key]?.remove(saved.id) }
            for id in collectionIds { byCollection[id, default: []].insert(saved.id) }
        }
        return saved.id
    }

    func deleteCopy(id: Int64) async throws {
        copies.update { $0.removeAll { $0.copy.id == id } }
    }

    func createCollection(name: String, description: String?) async throws -> Int64 {
        let id = lock.withLock {
            nextId += 1
            return nextId
        }
        collections.update { $0.append(CollectionSummary(id: id, name: name, description: description, kind: .custom, cards: 0)) }
        return id
    }
}

/// Sample data: Venusaur ex from 151 (`003/165`), as in the Android screenshots, in English and German, with a few
/// copies; and a Japanese promo without art for the placeholder.
enum PreviewCardDetail {
    static let cardId = "sv03.5-003"
    static let set = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international, code: "MEW")
    static let japaneseSet = CardSetEntity(id: "SV-P", name: "SV-P Promos", series: "Scarlet & Violet", language: "ja", printedTotal: 0, region: .jp, code: "SV-P")

    static let english = CardEntity(id: cardId, setId: "sv03.5", localId: "003", name: "Venusaur ex", language: "en", rarity: "Double Rare",
                                    energyType: .grass, imageUrl: nil, printings: Printings.ofKeys(["holo"]))
    static let german = CardEntity(id: cardId, setId: "sv03.5", localId: "003", name: "Bisaflor-ex", language: "de", rarity: "Double Rare",
                                   energyType: .grass, imageUrl: nil, printings: Printings.ofKeys(["holo"]))
    static let promo = CardEntity(id: "SVP-101", setId: "SV-P", localId: "101", name: "ピカチュウ", language: "ja")

    static let createdAt = PreviewPrices.today.minus(days: 20).startOfDayUTC.plus(hours: 9)

    static func copy(_ id: Int64, card: CardEntity, finish: Finish = .holo, condition: Condition? = .nearMint, quantity: Int = 1,
                     paid: Int64? = nil, currency: String? = nil, bought: LocalDate? = nil, grader: Grader? = nil, grade: String? = nil) -> CopyWithCard {
        CopyWithCard(
            copy: OwnedCopyEntity(id: id, uuid: "copy-\(id)", cardId: card.id, cardLanguage: card.language, quantity: quantity, finish: finish,
                                  condition: grader == nil ? condition : nil, grader: grader, grade: grade, purchasePriceCents: paid,
                                  purchaseCurrency: currency, purchaseDate: bought, createdAt: createdAt.plus(hours: id)),
            card: card,
            set: set
        )
    }

    /// Two English copies (one graded, one bought) and a German one, one of them in the Trade binder.
    static let copies: [CopyWithCard] = [
        copy(3, card: german, finish: .holo, condition: .lightlyPlayed),
        copy(2, card: english, finish: .holo, paid: 1250, currency: "USD", bought: PreviewPrices.today.minus(days: 30)),
        copy(1, card: english, finish: .holo, grader: .psa, grade: "9"),
    ]

    static let collections = [
        CollectionSummary(id: 7, name: "Trade binder", description: nil, kind: .custom, cards: 2),
        CollectionSummary(id: 8, name: "Grass deck", description: nil, kind: .custom, cards: 12),
    ]

    /// A store for the English print; `owned: false` has no copies, `wanted` puts it on the wishlist.
    static func store(owned: Bool = true, wanted: Bool = false) -> PreviewCardDetailStore {
        PreviewCardDetailStore(
            prints: [english, german, promo],
            copies: owned ? copies : [],
            sets: [set, japaneseSet],
            collections: collections,
            collectionCopyIds: owned ? [7: [2]] : [:],
            wishlist: wanted ? [english.key] : []
        )
    }

    /// Everything a card detail reads, in memory; `prices: false` leaves the price cache empty and failing.
    static func services(
        owned: Bool = true, wanted: Bool = false, prices: Bool = true, refresh: RefreshResult = .updated(cards: 1),
        refreshDelay: Duration = .zero, alerts: [PriceAlert]? = nil,
        notificationsUndetermined: Bool = false
    ) -> CardDetailServices {
        CardDetailServices(
            store: store(owned: owned, wanted: wanted),
            prices: PreviewPriceRepository(prices: prices ? PreviewPrices.prices(cardId: cardId) : [], refreshResult: refresh,
                                           refreshDelay: refreshDelay),
            history: PreviewPriceHistoryRepository(rows: PreviewPrices.history(cardId: cardId), today: PreviewPrices.today),
            alerts: PreviewPriceAlertStore(alerts: alerts ?? PreviewPrices.alerts(cardId: cardId, language: "en")),
            notificationsUndetermined: { notificationsUndetermined }
        )
    }
}
