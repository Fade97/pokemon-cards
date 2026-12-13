// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

// Port of `ui/scan/ScanTray.kt`.

/// Finish, edition and condition of a scanned copy. They start at the scan defaults (`CopyDefaults`); the `…Chosen`
/// flags turn true as the user picks each one, so the screen says "your choice" instead of "default". The camera never
/// sets them.
struct CopyVariant: Equatable, Sendable {
    var finish: Finish = .normal
    var edition: Edition = .unlimited
    var condition: Condition = .nearMint
    var finishChosen = false
    var editionChosen = false
    var conditionChosen = false

    var chosen: Bool { finishChosen || editionChosen || conditionChosen }

    func withFinish(_ value: Finish) -> CopyVariant {
        var copy = self
        copy.finish = value
        copy.finishChosen = true
        return copy
    }

    func withEdition(_ value: Edition) -> CopyVariant {
        var copy = self
        copy.edition = value
        copy.editionChosen = true
        return copy
    }

    func withCondition(_ value: Condition) -> CopyVariant {
        var copy = self
        copy.condition = value
        copy.conditionChosen = true
        return copy
    }

    /// The variant a copy of `card` is added with: the only finish it was printed in, else the defaults (#143).
    static func scanDefault(for card: RefCard) -> CopyVariant {
        CopyVariant(finish: Finish(rawValue: CopyDefaults.finishFor(printings: card.printings)) ?? .normal)
    }
}

/// One decision of this scanning session.
enum LastScan: Equatable, Sendable {
    case added(Added)
    case queued(Queued)

    /// Added to All Cards as copy `copyId`; `contributionId`: the crop queued for the open dataset, if any. `prices` are
    /// the card's cached prices (empty until known), `wishlistFound` says the copy is the first of a wanted print (#162).
    struct Added: Equatable, Sendable {
        var card: RefCard
        var copyId: Int64
        var contributionId: Int64? = nil
        var variant = CopyVariant()
        var prices: [CachedPriceEntity] = []
        var wishlistFound = false
        /// The viewfinder decision that added it: the hit is shown only while the camera still means this copy.
        var decision: Int64 = 0

        /// Its price in `source`'s own market for its finish and edition; nil when that market doesn't price it.
        func marketQuote(_ source: PriceSource) -> PriceQuote? {
            HitReveal.marketQuote(prices, source: source, cardLanguage: card.lang, finish: variant.finish, edition: variant.edition)
        }

        /// Its own price, as card screens show it: `primary`, or Cardmarket for a language TCGplayer doesn't price.
        func ownQuote(_ primary: PriceSource) -> PriceQuote? { marketQuote(primary.forLanguage(card.lang)) }

        /// This copy as a one-copy value in `source`, priced or not: what the session total adds up.
        func value(_ source: PriceSource) -> CollectionValue {
            guard let quote = marketQuote(source) else {
                return CollectionValue(amountMinor: 0, source: source, unpricedCopies: 1, pricedCopies: 0)
            }
            return CollectionValue(amountMinor: quote.amountMinor, source: source, unpricedCopies: 0, pricedCopies: 1)
        }
    }

    /// Saved to the review queue as item `itemId`.
    struct Queued: Equatable, Sendable {
        var card: RefCard
        var reason: ReviewReason
        var itemId: Int64
    }

    var card: RefCard {
        switch self {
        case let .added(added): added.card
        case let .queued(queued): queued.card
        }
    }

    var asAdded: Added? {
        if case let .added(added) = self { return added }
        return nil
    }

    var asQueued: Queued? {
        if case let .queued(queued) = self { return queued }
        return nil
    }
}

/// The tray of the Scan screen: this session's decisions, newest last, so Undo can take them back one at a time (#98).
/// Each entry names the exact copy or review item it created, so Undo never touches anything else: not cards added by
/// hand, not copies from an earlier session. Once `history` is empty, Undo is off.
struct ScanTray: Equatable, Sendable {
    /// How many decisions Undo can go back; older ones stay in the collection and the review queue.
    static let maxUndo = 50

    var history: [LastScan] = []
    /// Cards added to the collection in this session, minus undone ones.
    var added = 0
    /// Cards saved for review in this session ("need checking", #161), minus undone ones.
    var queued = 0
    /// The card the last Undo took back; cleared by the next decision.
    var removed: RefCard? = nil
    /// A card whose copy or review item could not be saved (#126); cleared by the next decision or Undo.
    var failed: RefCard? = nil
    /// Counts new decisions only (Undo leaves it), so the screen can confirm each one with a haptic.
    var decisions: Int64 = 0
    /// Added cards that left `history` (past `maxUndo`) and can't be undone or changed any more, valued once per
    /// market, so the session total still counts them (#162).
    var settled: [PriceSource: CollectionValue] = [:]
    /// The oldest price date among `settled`'s priced copies, per market, for the session total's date (#250).
    var settledDates: [PriceSource: Instant] = [:]

    var latest: LastScan? { history.last }

    /// Cards added or queued in this session, minus undone ones.
    var scanned: Int { added + queued }
    var canUndo: Bool { !history.isEmpty }

    private var addedHistory: [LastScan.Added] { history.compactMap(\.asAdded) }

    /// The session's added cards in `source`'s market (#162): the sum of the priced ones, and how many have no price
    /// there. Queued cards aren't in it, and Undo takes a card out again.
    func value(_ source: PriceSource) -> CollectionValue {
        addedHistory.reduce(settled[source] ?? .empty(source)) { $0 + $1.value(source) }
    }

    /// The oldest price date among the session's priced copies in `source`, as totals elsewhere (#250).
    func priceDate(_ source: PriceSource) -> Instant? {
        (addedHistory.compactMap { $0.marketQuote(source)?.priceDate } + [settledDates[source]].compactMap { $0 }).min()
    }

    func record(_ scan: LastScan) -> ScanTray {
        let all = history + [scan]
        let gone = all.dropLast(Self.maxUndo).compactMap(\.asAdded)
        var next = self
        next.history = Array(all.suffix(Self.maxUndo))
        next.settled = gone.reduce(settled) { values, copy in
            Dictionary(uniqueKeysWithValues: PriceSource.allCases.map { source in
                (source, (values[source] ?? .empty(source)) + copy.value(source))
            })
        }
        next.settledDates = gone.reduce(settledDates) { dates, copy in
            var result: [PriceSource: Instant] = [:]
            for source in PriceSource.allCases {
                if let date = [dates[source], copy.marketQuote(source)?.priceDate].compactMap({ $0 }).min() {
                    result[source] = date
                }
            }
            return result
        }
        if case .added = scan { next.added += 1 }
        if case .queued = scan { next.queued += 1 }
        next.removed = nil
        next.failed = nil
        next.decisions += 1
        return next
    }

    /// Saving `card` failed: nothing was added or queued, so the history stays as it is.
    func failed(_ card: RefCard) -> ScanTray {
        var next = self
        next.failed = card
        next.removed = nil
        return next
    }

    /// The newest decision and the tray without it; nil when there is nothing left to undo.
    func undo() -> (scan: LastScan, tray: ScanTray)? {
        guard let last = latest else { return nil }
        var next = self
        next.history.removeLast()
        if case .added = last { next.added = max(0, added - 1) }
        if case .queued = last { next.queued = max(0, queued - 1) }
        next.removed = last.card
        next.failed = nil
        return (last, next)
    }

    /// The user's `variant` for copy `copyId`, if that copy is still in the history.
    func withVariant(_ copyId: Int64, _ variant: CopyVariant) -> ScanTray {
        updating(copyId) { $0.variant = variant }
    }

    /// The card's `prices` for copy `copyId`, once they arrived after the scan (fetched for a card not cached yet).
    func withPrices(_ copyId: Int64, _ prices: [CachedPriceEntity]) -> ScanTray {
        updating(copyId) { $0.prices = prices }
    }

    private func updating(_ copyId: Int64, _ change: (inout LastScan.Added) -> Void) -> ScanTray {
        var next = self
        next.history = history.map { scan in
            guard case var .added(added) = scan, added.copyId == copyId else { return scan }
            change(&added)
            return .added(added)
        }
        return next
    }
}

/// The tray entry the camera's current `decision` produced, once its copy is saved; nil while that copy is still being
/// saved, so a second copy of a print never shows the first copy's price or wishlist find (#162).
func hitFor(_ latest: LastScan?, decision: Int64) -> LastScan.Added? {
    guard let added = latest?.asAdded, decision != 0, added.decision == decision else { return nil }
    return added
}
