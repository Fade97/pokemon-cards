// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// Ports of `data/scan/SessionReceipt.kt` and `data/scan/FirstGoal.kt`: pure rules over FoilarkCore values, kept with
// the Scan feature that shows them.

/// One print on a session receipt: `copies` of it, each worth `quote` in the receipt's market (nil: no price there).
struct ReceiptLine: Equatable, Sendable {
    var card: CardEntity
    var set: CardSetEntity
    var finish: Finish
    var edition: Edition
    var copies: Int
    var quote: PriceQuote?
}

/// What a scanning session added (#163), from the session ledger as the collection is now: Undo and later deletions
/// are already gone, changed finishes are priced as changed. `value` uses the same rule as the collection value (one
/// market, unpriced copies counted apart), so the receipt and Collections agree.
struct SessionReceipt: Equatable, Sendable {
    /// Copies added and still owned.
    var cards: Int
    var value: CollectionValue
    /// The oldest price date among the priced copies; nil without any.
    var priceDate: Instant?
    /// Set slots (set + collector number) that had no copy before this session.
    var newSlots: Int
    var sets: Int
    /// The most valuable print of the session; nil when nothing is priced.
    var bestFind: ReceiptLine?
    /// Every print, most valuable first, unpriced ones last.
    var lines: [ReceiptLine]

    var isEmpty: Bool { cards == 0 }

    /// The receipt of `session`'s copies. `before` are the numbers other copies in the same sets own (not from this
    /// session), to tell which slots are new; `pricesByCard` the cached prices, `source` the user's main market.
    static func build(
        session: [CopyWithCard], before: [SetNumber], pricesByCard: [String: [CachedPriceEntity]], source: PriceSource
    ) -> SessionReceipt {
        let value = PriceSelection.total(session.map(\.copy), pricesByCard: pricesByCard, source: source)
        struct GroupKey: Hashable {
            let id: String, language: String, finish: Finish, edition: Edition
        }
        var order: [GroupKey] = []
        var groups: [GroupKey: [CopyWithCard]] = [:]
        for copy in session {
            let key = GroupKey(id: copy.card.id, language: copy.card.language, finish: copy.copy.finish, edition: copy.copy.edition)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(copy)
        }
        let unsorted = order.map { key -> ReceiptLine in
            let group = groups[key]!
            let first = group[0]
            return ReceiptLine(
                card: first.card, set: first.set, finish: first.copy.finish, edition: first.copy.edition,
                copies: group.reduce(0) { $0 + $1.copy.quantity },
                quote: PriceSelection.quote(pricesByCard[first.card.id] ?? [], source: source, copy: first.copy)
            )
        }
        // Most valuable first, then by name; a stable sort keeps the ledger order for ties, as Kotlin's sortedWith.
        let lines = unsorted.enumerated().sorted { a, b in
            let pa = a.element.quote?.amountMinor ?? -1, pb = b.element.quote?.amountMinor ?? -1
            if pa != pb { return pa > pb }
            if a.element.card.name != b.element.card.name { return a.element.card.name < b.element.card.name }
            return a.offset < b.offset
        }.map(\.element)
        struct Slot: Hashable { let setId: String, number: String }
        let filledBefore = Set(before.map { Slot(setId: $0.setId, number: numberKey($0.localId)) })
        // EN, DE and FR prints of one number share a slot, as in the set grid (ADR 0010).
        let slots = Set(session.map { Slot(setId: $0.card.setId, number: numberKey($0.card.localId)) })
        return SessionReceipt(
            cards: session.reduce(0) { $0 + $1.copy.quantity },
            value: value,
            // The oldest quote's date, as the collection total and the "Oldest price from" label say (#250).
            priceDate: lines.compactMap { $0.quote?.priceDate }.min(),
            newSlots: slots.subtracting(filledBefore).count,
            sets: Set(session.map(\.card.setId)).count,
            bestFind: lines.first { $0.quote != nil },
            lines: lines
        )
    }
}

/// The first-run goal (#174): "Scan your first 10 cards, then see what they're worth". An empty app explains less than
/// it motivates; a small, reachable number gives the first session a point, and its end shows the reward.
///
/// The goal counts every copy in the collection (quantity included), not only this session's, so a first session cut
/// short continues where it stopped. Someone who already owns `target` cards when the Scan screen opens never sees it.
enum FirstGoal {
    static let target = 10

    enum State: Equatable, Sendable {
        /// `cards` of `target` so far.
        case progress(cards: Int)
        /// Reached on this screen: what the collection is worth now, in the user's main market.
        case reached(value: CollectionValue)
    }

    /// What the Scan screen shows, given the collection's size when the screen opened (`cardsAtStart`) and now
    /// (`cardsNow`); nil when the goal was already behind the user. Once reached it stays reached for the screen, even
    /// if Undo takes a card back, so the reward doesn't flicker away.
    static func state(cardsAtStart: Int, cardsNow: Int, reachedHere: Bool, value: CollectionValue) -> State? {
        if cardsAtStart >= target { return nil }
        if reachedHere || cardsNow >= target { return .reached(value: value) }
        return .progress(cards: cardsNow)
    }
}
