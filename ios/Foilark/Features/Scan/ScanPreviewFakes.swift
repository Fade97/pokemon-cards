// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

/// A synthetic camera picture for previews and screenshots: a dark table and, optionally, a card-shaped object at
/// `quad` (frame pixels), drawn aspect-fit like the camera preview. No card art (ADR 0009).
struct ScanSyntheticPicture: View {
    var frameWidth = ScanSamples.frameWidth
    var frameHeight = ScanSamples.frameHeight
    var quad: Quad? = ScanSamples.heldQuad

    var body: some View {
        Canvas { context, size in
            let fw = Double(frameWidth), fh = Double(frameHeight)
            let s = min(size.width / fw, size.height / fh)
            let ox = (size.width - fw * s) / 2, oy = (size.height - fh * s) / 2
            let frame = CGRect(x: ox, y: oy, width: fw * s, height: fh * s)
            context.fill(Path(frame), with: .linearGradient(
                Gradient(colors: [Color(argb: 0xFF3A3530), Color(argb: 0xFF221F1C)]),
                startPoint: CGPoint(x: frame.minX, y: frame.minY), endPoint: CGPoint(x: frame.maxX, y: frame.maxY)
            ))
            guard let quad else { return }
            func point(_ x: Double, _ y: Double) -> CGPoint {
                // Bilinear inside the quad: (0,0) top left, (1,1) bottom right.
                let top = quad[0] + (quad[1] - quad[0]) * x
                let bottom = quad[3] + (quad[2] - quad[3]) * x
                let p = top + (bottom - top) * y
                return CGPoint(x: ox + p.x * s, y: oy + p.y * s)
            }
            func area(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Path {
                var path = Path()
                path.move(to: point(x0, y0))
                path.addLine(to: point(x1, y0))
                path.addLine(to: point(x1, y1))
                path.addLine(to: point(x0, y1))
                path.closeSubpath()
                return path
            }
            context.fill(area(0, 0, 1, 1), with: .color(Color(argb: 0xFFE9C46A)))
            context.fill(area(0.05, 0.035, 0.95, 0.965), with: .color(Color(argb: 0xFFF4EFE6)))
            context.fill(area(0.09, 0.1, 0.91, 0.5), with: .linearGradient(
                Gradient(colors: [Color(argb: 0xFFE76F51), Color(argb: 0xFFF4A261)]),
                startPoint: point(0.09, 0.1), endPoint: point(0.91, 0.5)
            ))
            for (index, y) in [0.58, 0.66, 0.74].enumerated() {
                context.fill(area(0.1, y, index == 2 ? 0.6 : 0.88, y + 0.035), with: .color(Color(argb: 0xFFBDB5A6)))
            }
            context.fill(area(0.08, 0.92, 0.3, 0.945), with: .color(Color(argb: 0xFF6B645A)))
        }
        .background(PearlCamera.background)
        .accessibilityHidden(true)
    }
}

// In-memory stand-ins for the Scan screen's services and the recognition engine: SwiftUI previews, the screenshot test
// and the view model tests. No card art is in the repository, so the "camera" is a synthetic picture and the engine a
// script.

/// Sample cards and prices of the previews.
enum ScanSamples {
    static let set151 = CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en",
                                      printedTotal: 165, region: .international, code: "MEW")

    /// A holo-only card: the scan adds it as holo (#143).
    static let charizard = RefCard(key: "en/sv03.5-006", cardId: "sv03.5-006", lang: "en", setId: "sv03.5", setName: "151",
                                   localId: "006", official: 165, name: "Charizard ex", imageUrl: "", printingVariants: Printings.ofKeys(["holo"]))
    static let pikachu = RefCard(key: "en/sv03.5-025", cardId: "sv03.5-025", lang: "en", setId: "sv03.5", setName: "151",
                                 localId: "025", official: 165, name: "Pikachu", imageUrl: "")
    static let bulbasaur = RefCard(key: "en/sv03.5-001", cardId: "sv03.5-001", lang: "en", setId: "sv03.5", setName: "151",
                                   localId: "001", official: 165, name: "Bulbasaur", imageUrl: "")
    /// A Base Set card without known printings: its set had 1st-edition prints, so it goes to review (#145).
    static let baseCharizard = RefCard(key: "en/base1-4", cardId: "base1-4", lang: "en", setId: "base1", setName: "Base Set",
                                       localId: "4", official: 102, name: "Charizard", imageUrl: "")

    static let priceDate = Instant(epochMilliseconds: 1_794_880_800_000) // 2026-11-17T02:00:00Z

    static func price(_ cardId: String, _ minor: Int64, source: PriceSource = .cardmarket,
                      variant: PriceVariant = .normal) -> CachedPriceEntity {
        CachedPriceEntity(cardId: cardId, source: source, variant: variant, currency: source.currency, trend: minor,
                          low: nil, avg: nil, priceDate: priceDate, fetchedAt: priceDate)
    }

    static let prices: [String: [CachedPriceEntity]] = [
        charizard.cardId: [price(charizard.cardId, 4820), price(charizard.cardId, 5200, source: .tcgplayer, variant: .holo)],
        pikachu.cardId: [price(pikachu.cardId, 120), price(pikachu.cardId, 150, source: .tcgplayer)],
    ]

    /// The quad of a card held in the guide of a 960 × 1280 portrait frame.
    static let frameWidth = 960
    static let frameHeight = 1280
    static var heldQuad: Quad {
        let guide = ScanGuide.forFrame(width: frameWidth, height: frameHeight).box
        let inset = 14.0
        return Quad(Pt(guide[0].x + inset, guide[0].y + inset + 6), Pt(guide[1].x - inset, guide[1].y + inset),
                    Pt(guide[2].x - inset + 4, guide[2].y - inset), Pt(guide[3].x + inset, guide[3].y - inset - 4))
    }
}

extension AsyncStream where Element: Sendable {
    /// A stream that sends `value` and stays open, like a database observation without changes.
    static func scanStaying(_ value: Element) -> AsyncStream<Element> {
        AsyncStream { continuation in continuation.yield(value) }
    }
}

/// Broadcasts a value to any number of `AsyncStream`s, current value first (a tiny `StateFlow`).
final class ScanPreviewSubject<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]

    init(_ value: Value) { self.value = value }

    var current: Value { lock.withLock { value } }

    func send(_ newValue: Value) {
        let targets = lock.withLock { () -> [AsyncStream<Value>.Continuation] in
            value = newValue
            return Array(continuations.values)
        }
        for continuation in targets { continuation.yield(newValue) }
    }

    func update(_ change: (inout Value) -> Void) {
        let newValue = lock.withLock { () -> Value in
            change(&value)
            return value
        }
        send(newValue)
    }

    func stream() -> AsyncStream<Value> {
        AsyncStream { continuation in
            let id = UUID()
            let first = lock.withLock { () -> Value in
                continuations[id] = continuation
                return value
            }
            continuation.yield(first)
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                _ = self.lock.withLock { self.continuations.removeValue(forKey: id) }
            }
        }
    }
}

/// The collection, ledger and review queue in memory. Records what the screen asked for, for the tests.
final class PreviewScanStore: ScanSessionStore, ScanReviewQueueStore, ScanMilestoneStore, ScanContributionStore, @unchecked Sendable {
    struct Copy: Equatable, Sendable {
        var card: RefCard
        var variant: CopyVariant
        var targetUuid: String?
        var sessionId: String
    }

    struct Item: Equatable, Sendable {
        var card: RefCard
        var reason: ReviewReason
        var checkVariant: Bool
        var numberRead: String?
    }

    private let lock = NSLock()
    private var nextId: Int64 = 1
    private(set) var copiesById: [Int64: Copy] = [:]
    private(set) var items: [Int64: Item] = [:]
    private(set) var contributions: Set<Int64> = []
    /// Card keys on the wishlist, not owned yet.
    var wishlist: Set<String> = []
    /// Copies owned before the session (for the first goal and the receipt's new slots).
    var ownedBefore: Int
    /// Makes every write fail (#126).
    var failing = false
    /// The milestone the next `celebrate` returns.
    var nextMilestone: Milestone?

    private let reviewCount = ScanPreviewSubject(0)
    private let cardCount: ScanPreviewSubject<Int>
    private let ledger = ScanPreviewSubject<[Int64]>([])

    init(ownedBefore: Int = 0) {
        self.ownedBefore = ownedBefore
        cardCount = ScanPreviewSubject(ownedBefore)
    }

    var copies: [Int64: Copy] { lock.withLock { copiesById } }
    var reviewItems: [Int64: Item] { lock.withLock { items } }
    var contributed: Set<Int64> { lock.withLock { contributions } }

    private func newId() -> Int64 {
        lock.withLock {
            defer { nextId += 1 }
            return nextId
        }
    }

    // MARK: ScanSessionStore

    func addHit(card: RefCard, targetUuid: String?, sessionId: String) async throws -> ScanHit {
        if failing { throw ScanStoreMissing() }
        let id = newId()
        let found = lock.withLock { () -> Bool in
            copiesById[id] = Copy(card: card, variant: .scanDefault(for: card), targetUuid: targetUuid, sessionId: sessionId)
            return wishlist.remove(card.key) != nil
        }
        cardCount.update { $0 += 1 }
        ledger.update { $0.append(id) }
        return ScanHit(copyId: id, wishlistFound: found)
    }

    func setVariant(copyId: Int64, finish: Finish, edition: Edition, condition: Condition) async throws -> Bool {
        lock.withLock {
            guard var copy = copiesById[copyId] else { return false }
            copy.variant = CopyVariant(finish: finish, edition: edition, condition: condition)
            copiesById[copyId] = copy
            return true
        }
    }

    func undo(copyId: Int64) async throws -> Bool {
        let removed = lock.withLock { copiesById.removeValue(forKey: copyId) != nil }
        if removed {
            cardCount.update { $0 -= 1 }
            ledger.update { $0.removeAll { $0 == copyId } }
        }
        return removed
    }

    func observeSession(_ sessionId: String) -> AsyncStream<[CopyWithCard]> {
        let source = ledger.stream()
        return AsyncStream { continuation in
            let task = Task {
                for await ids in source { continuation.yield(self.session(ids, sessionId)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func session(_ ids: [Int64], _ sessionId: String) -> [CopyWithCard] {
        lock.withLock {
            ids.reversed().compactMap { id -> CopyWithCard? in
                guard let copy = copiesById[id], copy.sessionId == sessionId else { return nil }
                return Self.copyWithCard(id: id, copy)
            }
        }
    }

    static func copyWithCard(id: Int64, _ copy: Copy) -> CopyWithCard {
        let card = copy.card
        let set = CardSetEntity(id: card.setId, name: card.setName, series: "", language: card.lang,
                                printedTotal: card.official, region: .international)
        return CopyWithCard(
            copy: OwnedCopyEntity(id: id, cardId: card.cardId, cardLanguage: card.lang, finish: copy.variant.finish,
                                  edition: copy.variant.edition, condition: copy.variant.condition, createdAt: .epoch),
            card: CardEntity(id: card.cardId, setId: card.setId, localId: card.localId, name: card.name, language: card.lang),
            set: set
        )
    }

    func otherNumbersInSets(sessionId: String, setIds: [String]) async throws -> [SetNumber] { [] }

    func observeCardCount() -> AsyncStream<Int> { cardCount.stream() }

    func allCopies() async throws -> [OwnedCopyEntity] {
        lock.withLock { copiesById.map { Self.copyWithCard(id: $0.key, $0.value).copy } }
    }

    // MARK: ScanReviewQueueStore

    func observeCount() -> AsyncStream<Int> { reviewCount.stream() }

    func enqueue(cropJpeg: Data, candidates: [Match], numberRead: String?, reason: ReviewReason, checkVariant: Bool) async throws -> Int64 {
        if failing { throw ScanStoreMissing() }
        guard let best = candidates.first else { throw ScanStoreMissing() }
        let id = newId()
        let count = lock.withLock { () -> Int in
            items[id] = Item(card: best.card, reason: reason, checkVariant: checkVariant, numberRead: numberRead)
            return items.count
        }
        reviewCount.send(count)
        return id
    }

    func discard(itemId: Int64) async throws -> Bool {
        let (removed, count) = lock.withLock { () -> (Bool, Int) in
            let removed = items.removeValue(forKey: itemId) != nil
            return (removed, items.count)
        }
        reviewCount.send(count)
        return removed
    }

    // MARK: ScanMilestoneStore

    func seed() async throws {}

    func celebrate(setId: String, language: String) async throws -> Milestone? {
        lock.withLock {
            defer { nextMilestone = nil }
            return nextMilestone
        }
    }

    // MARK: ScanContributionStore

    func contribute(cardId: String, language: String, jpeg: Data) async throws -> Int64? {
        let id = newId()
        _ = lock.withLock { contributions.insert(id) }
        return id
    }

    func withdraw(id: Int64) async throws {
        _ = lock.withLock { contributions.remove(id) }
    }
}

/// Cached prices in memory; `refresh` "downloads" `remote` into the cache. `observeAll` sends again after every change,
/// as the database observation does.
final class PreviewScanPrices: PriceRepository, @unchecked Sendable {
    private let lock = NSLock()
    private let cache: ScanPreviewSubject<[String: [CachedPriceEntity]]>
    private let remote: [String: [CachedPriceEntity]]
    private var refreshed: [Set<String>] = []

    init(cached: [String: [CachedPriceEntity]] = ScanSamples.prices, remote: [String: [CachedPriceEntity]] = [:]) {
        cache = ScanPreviewSubject(cached)
        self.remote = remote
    }

    var refreshes: [Set<String>] { lock.withLock { refreshed } }

    /// A price that arrives later (another screen's fetch, the daily refresh).
    func store(_ prices: [CachedPriceEntity], for cardId: String) {
        cache.update { $0[cardId] = prices }
    }

    func observeAll() -> AsyncStream<[String: [CachedPriceEntity]]> { cache.stream() }

    func observe(cardId: String) -> AsyncStream<[CachedPriceEntity]> { .scanStaying(cache.current[cardId] ?? []) }

    func cached(cardId: String) async throws -> [CachedPriceEntity] { cache.current[cardId] ?? [] }

    func refresh(cardIds: Set<String>, force: Bool) async -> RefreshResult {
        lock.withLock { refreshed.append(cardIds) }
        var count = 0
        for id in cardIds {
            if let prices = remote[id] {
                store(prices, for: id)
                count += 1
            }
        }
        return .updated(cards: count)
    }
}

/// A recognition engine that recognizes whatever the script says: `card` held still in the guide, read with its number.
final class PreviewScanEngine: ScanEngine, @unchecked Sendable {
    struct Shot: Sendable {
        var detection: Detection?
        var card: RefCard?
        /// The number the OCR "reads"; nil reads nothing.
        var reading: NumberReading?
        var similarity: Float = 0.9
        var rivals: [Match] = []
    }

    private let lock = NSLock()
    private var shot: Shot
    private(set) var detectCalls = 0
    private(set) var ocrCalls = 0
    let cardCount: Int
    let minOutlineScore = defaultMinOutlineScore
    var backend: ScanBackend = .cpu

    init(shot: Shot = PreviewScanEngine.held(ScanSamples.charizard), cardCount: Int = 2_000) {
        self.shot = shot
        self.cardCount = cardCount
    }

    /// `card` held still in the guide, its number read.
    static func held(_ card: RefCard, reading: NumberReading? = nil) -> Shot {
        Shot(detection: Detection(quad: ScanSamples.heldQuad, score: 0.9), card: card,
             reading: reading ?? NumberReading(number: numberKey(card.localId), total: String(card.official)))
    }

    /// An empty table.
    static let nothing = Shot(detection: nil, card: nil, reading: nil)

    func show(_ shot: Shot) { lock.withLock { self.shot = shot } }

    var calls: (detect: Int, ocr: Int) { lock.withLock { (detectCalls, ocrCalls) } }

    func detect(_ frame: ScanFrame, area: PixelRect) async throws -> Detection? {
        let detection = lock.withLock {
            detectCalls += 1
            return shot.detection
        }
        // The scripted quad is drawn for a 960 × 1280 frame; a frame of another size (the demo's 480 × 640 still) gets
        // it scaled, so the outline lies on the card in the picture instead of overshooting it.
        guard let detection, frame.width > 0, frame.width != ScanSamples.frameWidth else { return detection }
        let scale = Double(frame.width) / Double(ScanSamples.frameWidth)
        let points = detection.quad.points.map { Pt($0.x * scale, $0.y * scale) }
        guard let quad = Quad(points: points) else { return detection }
        return Detection(quad: quad, score: detection.score)
    }

    func identify(_ frame: ScanFrame, detection: Detection?) async throws -> ScanIdentification {
        let shot = lock.withLock { self.shot }
        guard let card = shot.card else {
            let nobody = Match(index: 0, card: ScanSamples.pikachu, similarity: 0.1)
            return ScanIdentification(candidates: [nobody], reranked: [nobody], reading: nil,
                                      quad: detection?.quad ?? ScanSamples.heldQuad, cropJpeg: { nil })
        }
        let matches = [Match(index: 0, card: card, similarity: shot.similarity)] + shot.rivals
        return ScanIdentification(candidates: matches, reranked: matches, reading: nil,
                                  quad: detection?.quad ?? ScanSamples.heldQuad, cropJpeg: { Data([0xFF, 0xD8, 0xFF]) })
    }

    func readNumber(_ frame: ScanFrame, _ base: ScanIdentification) async -> ScanIdentification {
        let reading = lock.withLock { () -> NumberReading? in
            ocrCalls += 1
            return shot.reading
        }
        var result = base
        result.reading = reading
        result.reranked = rerank(candidates: base.candidates, reading: reading)
        return result
    }

    func startAcceleration() async {}

    func settledBackend() async -> ScanBackend { lock.withLock { backend } }
}

/// Packs for previews: an engine, or no languages with a download on its way.
@MainActor
final class PreviewScanPacks: ScanPackSource {
    var pendingLanguages: Set<String>
    var syncState: PackSyncState
    var installedKey = "preview"
    var load: ScanEngineLoad
    /// How often the engine was loaded.
    private(set) var loads = 0

    init(load: ScanEngineLoad = .loaded(PreviewScanEngine()), pending: Set<String> = [], sync: PackSyncState = PackSyncState()) {
        self.load = load
        pendingLanguages = pending
        syncState = sync
    }

    func loadScanEngine() async -> ScanEngineLoad {
        loads += 1
        return load
    }
}
