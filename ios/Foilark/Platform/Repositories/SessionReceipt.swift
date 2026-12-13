// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation

/// One print on a session receipt: `copies` of it, each worth `quote` in the receipt's market (nil: no price there).
/// Port of android `data/scan/SessionReceipt.kt`.
struct ReceiptLine: Sendable, Hashable {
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
struct SessionReceipt: Sendable, Hashable {
    /// Copies added and still owned.
    var cards: Int
    var value: CollectionValue
    /// The oldest price date among the priced lines; nil without any (#250).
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
        struct LineKey: Hashable {
            var id: String
            var language: String
            var finish: Finish
            var edition: Edition
        }
        // Kotlin `groupBy` keeps the order of first appearance; the sort below is stable on top of it.
        var order: [LineKey] = []
        var groups: [LineKey: [CopyWithCard]] = [:]
        for copy in session {
            let key = LineKey(id: copy.card.id, language: copy.card.language, finish: copy.copy.finish, edition: copy.copy.edition)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(copy)
        }
        let unsorted = order.map { key -> ReceiptLine in
            let group = groups[key]!
            let first = group[0]
            return ReceiptLine(
                card: first.card,
                set: first.set,
                finish: first.copy.finish,
                edition: first.copy.edition,
                copies: group.reduce(0) { $0 + $1.copy.quantity },
                quote: PriceSelection.quote(pricesByCard[first.card.id] ?? [], source: source, copy: first.copy)
            )
        }
        let lines = unsorted.enumerated().sorted { a, b in
            let amountA = a.element.quote?.amountMinor ?? -1
            let amountB = b.element.quote?.amountMinor ?? -1
            if amountA != amountB { return amountA > amountB }
            if a.element.card.name != b.element.card.name { return a.element.card.name < b.element.card.name }
            return a.offset < b.offset
        }.map(\.element)
        let filledBefore = Set(before.map { Slot(setId: $0.setId, number: numberKey($0.localId)) })
        let slots = Set(session.map { Slot(setId: $0.card.setId, number: numberKey($0.card.localId)) })
        return SessionReceipt(
            cards: session.reduce(0) { $0 + $1.copy.quantity },
            value: value,
            priceDate: lines.compactMap { $0.quote?.priceDate }.min(),
            newSlots: slots.filter { !filledBefore.contains($0) }.count,
            sets: Set(session.map(\.card.setId)).count,
            bestFind: lines.first { $0.quote != nil },
            lines: lines
        )
    }

    /// EN, DE and FR prints of one number share a slot, as in the set grid (ADR 0010).
    private struct Slot: Hashable {
        var setId: String
        var number: String
    }
}

/// The scanning session ledger (#163): which copies one visit of the Scan screen added, and its receipt. Android reads
/// `ScanSessionDao` from `ScanViewModel`; here the data half sits next to `ScanRepository`.
final class ScanSessionRepository: Sendable {
    private let database: AppDatabase

    init(database: AppDatabase) { self.database = database }

    /// A new session id, one per visit of the Scan screen (Kotlin `UUID.randomUUID().toString()`).
    static func newSessionId() -> String { UUID().uuidString.lowercased() }

    /// The session's copies that still exist, newest first.
    func observeSession(_ sessionId: String) -> AsyncStream<[CopyWithCard]> { database.observeSession(sessionId) }

    /// The receipt of `sessionId` in the market `source`, again after every change to the copies, the ledger or the
    /// cached prices (Kotlin `combine(observeSession, prices.observeAll(), priceSource).mapLatest { … }`).
    func observeReceipt(_ sessionId: String, source: PriceSource) -> AsyncStream<SessionReceipt> {
        database.observe { db in
            let sessions = ScanSessionDao(db)
            let copies = try sessions.session(sessionId)
            let setIds = Self.distinct(copies.map(\.card.setId))
            let before = setIds.isEmpty ? [] : try sessions.otherNumbersInSets(sessionId, setIds: setIds)
            let prices = Dictionary(grouping: try CatalogDao(db).allPrices(), by: \.cardId)
            return SessionReceipt.build(session: copies, before: before, pricesByCard: prices, source: source)
        }
    }

    private static func distinct(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
