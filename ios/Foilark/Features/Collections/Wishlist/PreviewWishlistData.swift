// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// The wishlist's store in memory for SwiftUI previews, the screenshot tests and the view model tests. The list follows
/// the wanted prints and the owned copies as the database does: adding a copy of a wanted print makes it "found"
/// (`WantedWithCard.found`), removing the entry deletes only the entry.
final class PreviewWishlistStore: WishlistStore, @unchecked Sendable {
    struct Content: Sendable {
        var wanted: [WantedCardEntity]
        /// Copies owned per print.
        var owned: [CardKey: Int]
    }

    let content: PreviewSubject<Content>
    private let cards: [CardKey: (card: CardEntity, set: CardSetEntity)]

    init(wanted: [WantedCardEntity], owned: [CardKey: Int] = [:], cards: [(CardEntity, CardSetEntity)]) {
        content = PreviewSubject(Content(wanted: wanted, owned: owned))
        self.cards = Dictionary(uniqueKeysWithValues: cards.map { ($0.0.key, (card: $0.0, set: $0.1)) })
    }

    func observeWishlist() -> AsyncStream<[WantedWithCard]> {
        let source = content.stream()
        let cards = cards
        return AsyncStream { continuation in
            let task = Task {
                for await content in source {
                    let entries = content.wanted.compactMap { wanted -> WantedWithCard? in
                        guard let known = cards[wanted.cardKey] else { return nil }
                        return WantedWithCard(wanted: wanted, card: known.card, set: known.set, owned: content.owned[wanted.cardKey] ?? 0)
                    }
                    continuation.yield(WishlistRules.ordered(entries))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func removeFromWishlist(_ print: CardKey) async throws {
        content.update { $0.wanted.removeAll { $0.cardKey == print } }
    }

    /// The user adds a copy of `print`: a wanted one is found from now on.
    func addCopy(of print: CardKey) {
        content.update { $0.owned[print, default: 0] += 1 }
    }

    /// The user puts `print` on the wishlist (card detail's "Add to wishlist").
    func want(_ print: CardKey, at createdAt: Instant) {
        content.update { content in
            guard WishlistRules.shouldInsert(print, into: content.wanted) else { return }
            let id = (content.wanted.map(\.id).max() ?? 0) + 1
            content.wanted.append(WantedCardEntity(id: id, uuid: "wanted-\(id)", cardId: print.id, cardLanguage: print.language, createdAt: createdAt))
        }
    }
}

/// Sample data: a mix of still wanted and found prints, in two languages.
enum PreviewWishlist {
    static let set151 = PreviewCollectionDetail.set151
    static let surging = PreviewCollectionDetail.surging
    static let base = PreviewCollectionDetail.base

    static let venusaur = CardEntity(id: "sv03.5-003", setId: "sv03.5", localId: "003", name: "Venusaur ex", language: "en")
    static let glurak = CardEntity(id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Glurak-ex", language: "de")
    static let pikachuEx = PreviewCollectionDetail.pikachuEx
    static let charizard = PreviewCollectionDetail.charizard
    static let charizardEx = PreviewCollectionDetail.charizardEx

    static func entry(_ id: Int64, _ card: CardEntity, ageDays: Int64) -> WantedCardEntity {
        WantedCardEntity(
            id: id, uuid: "wanted-\(id)", cardId: card.id, cardLanguage: card.language,
            createdAt: PreviewPrices.today.startOfDayUTC.plus(hours: 9).minus(days: ageDays)
        )
    }

    /// Venusaur ex and the Base Set Charizard still wanted, the German Glurak-ex found, Pikachu ex found with two copies.
    static func store(empty: Bool = false) -> PreviewWishlistStore {
        PreviewWishlistStore(
            wanted: empty ? [] : [entry(1, venusaur, ageDays: 1), entry(2, glurak, ageDays: 2), entry(3, pikachuEx, ageDays: 3), entry(4, charizard, ageDays: 4)],
            owned: [glurak.key: 1, pikachuEx.key: 2],
            cards: [(venusaur, set151), (glurak, set151), (pikachuEx, surging), (charizard, base), (charizardEx, set151)]
        )
    }
}
