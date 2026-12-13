// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The collection detail's store in memory for SwiftUI previews, the screenshot tests and the view model tests. Writes
/// change what the streams emit, so the screen follows them as it follows the database.
final class PreviewCollectionDetailStore: CollectionDetailStore, @unchecked Sendable {
    struct Content: Sendable {
        /// Every owned copy, newest first (All Cards).
        var copies: [CopyWithCard]
        var binders: [CollectionEntity]
        /// Binder id → ids of the copies in it.
        var membership: [Int64: Set<Int64>]
    }

    let content: PreviewSubject<Content>

    init(copies: [CopyWithCard], binders: [CollectionEntity], membership: [Int64: Set<Int64>]) {
        content = PreviewSubject(Content(copies: copies.sorted { CollectionRules.newestFirst($0.copy, $1.copy) }, binders: binders, membership: membership))
    }

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> {
        mapped { $0.copies }
    }

    func observeCollection(id: Int64) -> AsyncStream<CollectionEntity?> {
        mapped { content in content.binders.first { $0.id == id } }
    }

    func observeCopiesInCollection(id: Int64) -> AsyncStream<[CopyWithCard]> {
        mapped { content in
            let ids = content.membership[id] ?? []
            return content.copies.filter { ids.contains($0.copy.id) }
        }
    }

    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> {
        mapped { content in
            content.binders.map { binder in
                let ids = content.membership[binder.id] ?? []
                let cards = content.copies.filter { ids.contains($0.copy.id) }.reduce(0) { $0 + $1.copy.quantity }
                return CollectionSummary(
                    id: binder.id, name: binder.name, description: binder.description, kind: binder.kind, cards: cards,
                    coverCopyUuid: binder.coverCopyUuid
                )
            }
        }
    }

    func updateCollection(id: Int64, name: String, description: String?, coverCopyUuid: String?) async throws {
        content.update { content in
            guard let index = content.binders.firstIndex(where: { $0.id == id }) else { return }
            content.binders[index] = content.binders[index].updated(
                name: name, description: description, coverCopyUuid: coverCopyUuid, now: .now()
            )
        }
    }

    func deleteCollection(id: Int64) async throws {
        content.update { content in
            content.binders.removeAll { $0.id == id }
            content.membership[id] = nil
        }
    }

    private func mapped<T: Sendable>(_ transform: @escaping @Sendable (Content) -> T) -> AsyncStream<T> {
        let source = content.stream()
        return AsyncStream { continuation in
            let task = Task {
                for await value in source { continuation.yield(transform(value)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Sample data as in the Android screenshots: the Trade binder with a Pikachu and a German Glurak-ex (whose euro price
/// is not in a dollar total), and All Cards with more cards of 151, Surging Sparks and Base Set.
enum PreviewCollectionDetail {
    static let today = PreviewPrices.today
    static let tradeBinderId: Int64 = 7
    static let emptyBinderId: Int64 = 8

    static let set151 = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international, code: "MEW")
    static let surging = CardSetEntity(id: "sv08", name: "Surging Sparks", series: "Scarlet & Violet", language: "en", printedTotal: 191, region: .international, code: "SSP")
    static let base = CardSetEntity(id: "base1", name: "Base Set", series: "Base", language: "en", printedTotal: 102, region: .international, code: "BS")

    static let pikachu = CardEntity(id: "sv03.5-025", setId: "sv03.5", localId: "025", name: "Pikachu", language: "en")
    static let glurak = CardEntity(id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Glurak-ex", language: "de")
    static let charizardEx = CardEntity(id: "sv03.5-199", setId: "sv03.5", localId: "199", name: "Charizard ex", language: "en")
    static let pikachuEx = CardEntity(id: "sv08-057", setId: "sv08", localId: "057", name: "Pikachu ex", language: "en")
    static let charizard = CardEntity(id: "base1-4", setId: "base1", localId: "4", name: "Charizard", language: "en")

    static func copy(
        _ id: Int64, _ card: CardEntity, in set: CardSetEntity, finish: Finish = .holo, quantity: Int = 1,
        condition: Condition = .nearMint, bought: LocalDate? = nil, ageDays: Int64 = 0
    ) -> CopyWithCard {
        CopyWithCard(
            copy: OwnedCopyEntity(
                id: id, uuid: "copy-\(id)", cardId: card.id, cardLanguage: card.language, quantity: quantity, finish: finish,
                condition: condition, purchaseDate: bought,
                createdAt: today.startOfDayUTC.plus(hours: 9).minus(days: ageDays)
            ),
            card: card,
            set: set
        )
    }

    /// Newest first, as All Cards lists them.
    static let copies: [CopyWithCard] = [
        copy(1, pikachu, in: set151, finish: .reverseHolo, ageDays: 1),
        copy(2, glurak, in: set151, bought: LocalDate(year: 2026, month: 3, day: 12), ageDays: 2),
        copy(3, pikachuEx, in: surging, quantity: 2, ageDays: 3),
        copy(4, charizard, in: base, condition: .lightlyPlayed, ageDays: 4),
        copy(5, charizardEx, in: set151, ageDays: 5),
    ]

    static func binder(_ id: Int64, _ name: String, description: String? = nil, cover: String? = nil) -> CollectionEntity {
        CollectionEntity(
            id: id, uuid: "binder-\(id)", name: name, description: description, kind: .custom,
            updatedAt: today.startOfDayUTC, coverCopyUuid: cover
        )
    }

    static func store(
        binders: [CollectionEntity]? = nil, membership: [Int64: Set<Int64>]? = nil, copies: [CopyWithCard]? = nil
    ) -> PreviewCollectionDetailStore {
        PreviewCollectionDetailStore(
            copies: copies ?? Self.copies,
            binders: binders ?? [binder(tradeBinderId, "Trade binder"), binder(emptyBinderId, "Grass deck", description: "Nothing yet")],
            membership: membership ?? [tradeBinderId: [1, 2]]
        )
    }

    private static func price(
        _ card: CardEntity, _ source: PriceSource, _ variant: PriceVariant, _ amount: Int64, weekAgo: Int64? = nil
    ) -> CachedPriceEntity {
        CachedPriceEntity(
            cardId: card.id, source: source, variant: variant, currency: source.currency, trend: amount, low: nil, avg: nil,
            priceDate: today.startOfDayUTC, fetchedAt: PreviewPrices.fetchedAt, weekAgoMinor: weekAgo,
            weekAgoDate: weekAgo == nil ? nil : today.minus(days: 7)
        )
    }

    /// TCGplayer's and Cardmarket's prices: the German copy has only the euro one, the 151 Charizard ex none.
    static let prices: [CachedPriceEntity] = [
        price(pikachu, .tcgplayer, .reverseHolo, 67, weekAgo: 60),
        price(pikachu, .cardmarket, .reverseHolo, 61),
        price(glurak, .cardmarket, .normal, 787, weekAgo: 810),
        price(pikachuEx, .tcgplayer, .holo, 1_250, weekAgo: 1_250),
        price(charizard, .tcgplayer, .holo, 21_500, weekAgo: 20_000),
    ]

    /// Two weeks of daily history for the cards above, ending at today's price, for the Pro amounts.
    static var history: [PriceHistoryEntity] {
        func series(_ card: CardEntity, _ source: PriceSource, _ variant: PriceVariant, now: Int64, weekAgo: Int64) -> [PriceHistoryEntity] {
            var byMonth: [YearMonth: [(LocalDate, Int64?)]] = [:]
            for back in stride(from: 14, through: 0, by: -1) {
                let day = today.minus(days: Int64(back))
                let amount = back >= 7 ? weekAgo : now
                byMonth[day.yearMonth, default: []].append((day, amount))
            }
            return byMonth.keys.sorted().map { month in
                PriceHistoryCodec.entity(cardId: card.id, source: source, variant: variant, month: month, points: byMonth[month]!)
            }
        }
        return series(pikachu, .tcgplayer, .reverseHolo, now: 67, weekAgo: 60)
            + series(glurak, .cardmarket, .normal, now: 787, weekAgo: 810)
            + series(pikachuEx, .tcgplayer, .holo, now: 1_250, weekAgo: 1_250)
            + series(charizard, .tcgplayer, .holo, now: 21_500, weekAgo: 20_000)
    }

    static func services(
        store: PreviewCollectionDetailStore? = nil, prices: [CachedPriceEntity]? = nil
    ) -> CollectionDetailServices {
        CollectionDetailServices(
            store: store ?? Self.store(),
            prices: PreviewPriceRepository(prices: prices ?? Self.prices),
            history: PreviewPriceHistoryRepository(rows: history, today: today)
        )
    }
}
