// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import UIKit

/// The review queue as a live in-memory list, for SwiftUI previews, the screenshot tests and the view model tests: three
/// sample scans (two cards in two languages, a Base Set Charizard that asks for its edition, a Pikachu whose number could
/// not be read), with the Android rules for confirming, undoing, picking by hand, skipping and removing. Not a stand-in
/// for the GRDB repository, which runs the same rules inside a transaction.
final class PreviewReviewRepository: ReviewRepository, @unchecked Sendable {
    /// A copy the queue's Confirm added (`OwnedCopyEntity` in the database).
    struct AddedCopy: Equatable, Sendable {
        var id: Int64
        var cardId: String
        var language: String
        var finish: Finish
        var edition: Edition
        var condition: Condition
        var quantity: Int
        var targetUuid: String?
    }

    /// The most a hand pick can ever have, after the pipeline's three: `ReviewQueueRepository.PICKED_RANK`.
    static let pickedRank = 3

    private let lock = NSLock()
    private var entities: [ReviewItemEntity]
    private var candidateRows: [Int64: [ReviewCandidateEntity]]
    private var copies: [AddedCopy] = []
    private var nextCopyId: Int64 = 1
    private var clockTick: Int64 = 0
    private var target: CollectionEntity?
    private var itemObservers: [UUID: AsyncStream<[ReviewItem]>.Continuation] = [:]
    private var countObservers: [UUID: AsyncStream<Int>.Continuation] = [:]
    private var targetObservers: [UUID: AsyncStream<CollectionEntity?>.Continuation] = [:]
    private let catalog: [CardKey: (card: CardEntity, set: CardSetEntity)]
    private let filesDir: URL
    /// Makes the next write of this kind fail, once (`confirm`, `discard`, `undo`, `skip`, `save`, `pick`).
    private var failNext: Set<String> = []
    private let sampleRows: () -> ([ReviewItemEntity], [Int64: [ReviewCandidateEntity]])

    /// `target`: the custom collection scans go into besides All Cards.
    init(items: Sample = .three, target: CollectionEntity? = nil) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("review-preview-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.filesDir = directory
        self.catalog = Self.sampleCatalog
        self.target = target
        let rows = Self.rows(for: items, filesDir: directory)
        self.entities = rows.0
        self.candidateRows = rows.1
        self.sampleRows = { Self.rows(for: .three, filesDir: directory) }
    }

    deinit { try? FileManager.default.removeItem(at: filesDir) }

    enum Sample: Sendable {
        case empty, one, three
    }

    // MARK: Test hooks

    var addedCopies: [AddedCopy] { lock.withLock { copies } }

    func setScanTarget(_ collection: CollectionEntity?) {
        let observers = lock.withLock { () -> [AsyncStream<CollectionEntity?>.Continuation] in
            target = collection
            return Array(targetObservers.values)
        }
        observers.forEach { $0.yield(collection) }
    }

    func failNextWrite(_ kind: String) { lock.withLock { _ = failNext.insert(kind) } }

    var storedItems: [ReviewItemEntity] { lock.withLock { entities.sorted { ($0.queuedAt, $0.id) < ($1.queuedAt, $1.id) } } }

    func storedCandidates(_ itemId: Int64) -> [ReviewCandidateEntity] { lock.withLock { candidateRows[itemId] ?? [] } }

    // MARK: ReviewRepository

    func observeItems() -> AsyncStream<[ReviewItem]> {
        let (stream, continuation) = AsyncStream<[ReviewItem]>.makeStream()
        let id = UUID()
        let first = lock.withLock { () -> [ReviewItem] in
            itemObservers[id] = continuation
            return currentItems()
        }
        continuation.yield(first)
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.itemObservers.removeValue(forKey: id) } }
        return stream
    }

    func observeCount() -> AsyncStream<Int> {
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        let id = UUID()
        let first = lock.withLock { () -> Int in
            countObservers[id] = continuation
            return entities.count
        }
        continuation.yield(first)
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.countObservers.removeValue(forKey: id) } }
        return stream
    }

    func observeScanTarget() -> AsyncStream<CollectionEntity?> {
        let (stream, continuation) = AsyncStream<CollectionEntity?>.makeStream()
        let id = UUID()
        let first = lock.withLock { () -> CollectionEntity? in
            targetObservers[id] = continuation
            return target
        }
        continuation.yield(first)
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { _ = self?.targetObservers.removeValue(forKey: id) } }
        return stream
    }

    func scanTargetUuid() async -> String? { lock.withLock { target?.uuid } }

    func confirm(
        itemId: Int64, rank: Int, finish: Finish, edition: Edition, condition: Condition, quantity: Int, targetUuid: String?
    ) async throws -> ConfirmedReview {
        try failIfAsked("confirm")
        precondition(quantity >= 1, "quantity must be at least 1, was \(quantity)")
        let result = try lock.withLock { () throws -> ConfirmedReview in
            guard let item = entities.first(where: { $0.id == itemId }) else { throw PreviewReviewError.itemGone(itemId) }
            let candidates = candidateRows[itemId] ?? []
            guard let candidate = candidates.first(where: { $0.rank == rank }) else { throw PreviewReviewError.noCandidate(itemId, rank) }
            let copyId = nextCopyId
            nextCopyId += 1
            copies.append(AddedCopy(
                id: copyId, cardId: candidate.cardId, language: candidate.cardLanguage, finish: finish, edition: edition,
                condition: condition, quantity: quantity, targetUuid: targetUuid.flatMap { $0 == target?.uuid ? $0 : nil }
            ))
            entities.removeAll { $0.id == itemId }
            candidateRows[itemId] = nil
            let crop = try? Data(contentsOf: filesDir.appendingPathComponent(item.cropPath))
            return ConfirmedReview(copyId: copyId, item: item, candidates: candidates, cropJpeg: crop)
        }
        publish()
        return result
    }

    func undoConfirm(_ confirmed: ConfirmedReview) async throws -> Bool {
        try failIfAsked("undo")
        let restored = lock.withLock { () -> Bool in
            guard copies.contains(where: { $0.id == confirmed.copyId }) else { return false }
            copies.removeAll { $0.id == confirmed.copyId }
            entities.append(confirmed.item)
            candidateRows[confirmed.item.id] = confirmed.candidates
            return true
        }
        if restored { publish() }
        return restored
    }

    func pickCard(itemId: Int64, cardId: String, language: String) async throws -> PickedCandidate? {
        try failIfAsked("pick")
        let picked = lock.withLock { () -> PickedCandidate? in
            guard let index = entities.firstIndex(where: { $0.id == itemId }) else { return nil }
            var rows = candidateRows[itemId] ?? []
            rows.removeAll { $0.rank == Self.pickedRank || ($0.cardId == cardId && $0.cardLanguage == language) }
            rows.append(ReviewCandidateEntity(
                itemId: itemId, rank: Self.pickedRank, cardId: cardId, cardLanguage: language,
                similarity: ReviewCandidateEntity.pickedByHand
            ))
            candidateRows[itemId] = rows.sorted { $0.rank < $1.rank }
            entities[index].draftRank = Self.pickedRank
            return PickedCandidate(rank: Self.pickedRank, checkVariant: entities[index].checkVariant)
        }
        if picked != nil { publish() }
        return picked
    }

    func saveDraft(
        itemId: Int64, rank: Int?, finish: Finish?, edition: Edition?, condition: Condition?, quantity: Int?
    ) async throws -> Bool {
        try failIfAsked("save")
        let saved = lock.withLock { () -> Bool in
            guard let index = entities.firstIndex(where: { $0.id == itemId }) else { return false }
            entities[index].draftRank = rank
            entities[index].draftFinish = finish
            entities[index].draftEdition = edition
            entities[index].draftCondition = condition
            entities[index].draftQuantity = quantity
            return true
        }
        if saved { publish() }
        return saved
    }

    func skip(itemId: Int64) async throws -> Bool {
        try failIfAsked("skip")
        let moved = lock.withLock { () -> Bool in
            guard let index = entities.firstIndex(where: { $0.id == itemId }) else { return false }
            clockTick += 1
            let latest = entities.map(\.queuedAt).max() ?? .epoch
            entities[index].queuedAt = Instant(epochMilliseconds: latest.epochMilliseconds + clockTick)
            return true
        }
        if moved { publish() }
        return moved
    }

    func discard(itemId: Int64) async throws -> Bool {
        try failIfAsked("discard")
        let removed = lock.withLock { () -> Bool in
            guard let item = entities.first(where: { $0.id == itemId }) else { return false }
            entities.removeAll { $0.id == itemId }
            candidateRows[itemId] = nil
            try? FileManager.default.removeItem(at: filesDir.appendingPathComponent(item.cropPath))
            return true
        }
        if removed { publish() }
        return removed
    }

    func addSampleItems() async throws {
        lock.withLock {
            let rows = sampleRows()
            let used = Set(entities.map(\.id))
            let offset = (used.max() ?? 0) + 100
            for var entity in rows.0 {
                let oldId = entity.id
                entity.id += offset
                entities.append(entity)
                candidateRows[entity.id] = (rows.1[oldId] ?? []).map {
                    ReviewCandidateEntity(itemId: entity.id, rank: $0.rank, cardId: $0.cardId, cardLanguage: $0.cardLanguage, similarity: $0.similarity)
                }
            }
        }
        publish()
    }

    // MARK: Internals

    private func failIfAsked(_ kind: String) throws {
        let fail = lock.withLock { failNext.remove(kind) != nil }
        if fail { throw PreviewReviewError.failed(kind) }
    }

    /// Must run under `lock`.
    private func currentItems() -> [ReviewItem] {
        entities.sorted { ($0.queuedAt, $0.id) < ($1.queuedAt, $1.id) }.map { entity in
            let candidates = (candidateRows[entity.id] ?? []).sorted { $0.rank < $1.rank }.compactMap { row -> ReviewCandidate? in
                guard let found = catalog[CardKey(id: row.cardId, language: row.cardLanguage)] else { return nil }
                return ReviewCandidate(rank: row.rank, similarity: row.similarity, card: found.card, set: found.set)
            }
            return ReviewItem(entity: entity, cropURL: filesDir.appendingPathComponent(entity.cropPath), candidates: candidates)
        }
    }

    private func publish() {
        let (items, count, itemObs, countObs) = lock.withLock {
            (currentItems(), entities.count, Array(itemObservers.values), Array(countObservers.values))
        }
        itemObs.forEach { $0.yield(items) }
        countObs.forEach { $0.yield(count) }
    }

    // MARK: Sample data

    private static let sets: [String: CardSetEntity] = [
        "sv03.5": CardSetEntity(id: "sv03.5", name: "151", series: "Scarlet & Violet", language: "en", printedTotal: 165, region: .international, code: "MEW"),
        "sv03": CardSetEntity(id: "sv03", name: "Obsidian Flames", series: "Scarlet & Violet", language: "en", printedTotal: 197, region: .international, code: "OBF"),
        "base1": CardSetEntity(id: "base1", name: "Base Set", series: "Base", language: "en", printedTotal: 102, region: .international, code: "BS"),
    ]

    private static let sampleCatalog: [CardKey: (card: CardEntity, set: CardSetEntity)] = {
        func entry(_ card: CardEntity) -> (CardKey, (card: CardEntity, set: CardSetEntity)) {
            (card.key, (card, sets[card.setId]!))
        }
        return Dictionary(uniqueKeysWithValues: [
            entry(CardEntity(
                id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Glurak-ex", language: "de", rarity: "Double Rare",
                energyType: .fire, imageUrl: "https://assets.tcgdex.net/de/sv/sv03.5/006"
            )),
            entry(CardEntity(
                id: "sv03.5-006", setId: "sv03.5", localId: "006", name: "Charizard ex", language: "en", rarity: "Double Rare",
                energyType: .fire, imageUrl: "https://assets.tcgdex.net/en/sv/sv03.5/006"
            )),
            entry(CardEntity(
                id: "sv03-125", setId: "sv03", localId: "125", name: "Charizard ex", language: "en", rarity: "Double Rare",
                energyType: .darkness, imageUrl: "https://assets.tcgdex.net/en/sv/sv03/125"
            )),
            entry(CardEntity(
                id: "base1-4", setId: "base1", localId: "4", name: "Charizard", language: "en", rarity: "Rare Holo",
                energyType: .fire, imageUrl: "https://assets.tcgdex.net/en/base/base1/4",
                printings: Printings.ofKeys(["holo", "firstEdition"])
            )),
            entry(CardEntity(
                id: "base1-58", setId: "base1", localId: "58", name: "Pikachu", language: "en", rarity: "Common",
                energyType: .lightning, imageUrl: "https://assets.tcgdex.net/en/base/base1/58",
                printings: Printings.ofKeys(["normal", "firstEdition"])
            )),
            entry(CardEntity(
                id: "sv03.5-025", setId: "sv03.5", localId: "025", name: "Pikachu", language: "en", rarity: "Common",
                energyType: .lightning, imageUrl: "https://assets.tcgdex.net/en/sv/sv03.5/025",
                printings: Printings.ofKeys(["normal", "reverse"])
            )),
            entry(CardEntity(
                id: "sv03.5-173", setId: "sv03.5", localId: "173", name: "Pikachu", language: "en", rarity: "Illustration Rare",
                energyType: .lightning, imageUrl: "https://assets.tcgdex.net/en/sv/sv03.5/173",
                printings: Printings.ofKeys(["holo"])
            )),
        ])
    }()

    private static func rows(for sample: Sample, filesDir: URL) -> ([ReviewItemEntity], [Int64: [ReviewCandidateEntity]]) {
        let specs: [(reason: ReviewReason, read: String?, check: Bool, picks: [(String, String, Float)], tint: UIColor)] = [
            (.similarCards, "006/165", false,
             [("sv03.5-006", "de", 0.74), ("sv03.5-006", "en", 0.73), ("sv03-125", "en", 0.61)], UIColor(red: 0.55, green: 0.60, blue: 0.63, alpha: 1)),
            (.checkVariant, "4/102", true,
             [("base1-4", "en", 0.92)], UIColor(red: 0.78, green: 0.55, blue: 0.30, alpha: 1)),
            (.numberNotRead, nil, false,
             [("sv03.5-025", "en", 0.81), ("sv03.5-173", "en", 0.78), ("base1-58", "en", 0.74)], UIColor(red: 0.80, green: 0.68, blue: 0.20, alpha: 1)),
        ]
        let count: Int
        switch sample {
        case .empty: count = 0
        case .one: count = 1
        case .three: count = 3
        }
        var entities: [ReviewItemEntity] = []
        var rows: [Int64: [ReviewCandidateEntity]] = [:]
        for index in 0..<count {
            let spec = specs[index]
            let id = Int64(index + 1)
            let path = "review/sample-\(id).jpg"
            writeCrop(to: filesDir.appendingPathComponent(path), tint: spec.tint)
            entities.append(ReviewItemEntity(
                id: id, uuid: "preview-\(id)", cropPath: path, numberRead: spec.read, reason: spec.reason, checkVariant: spec.check,
                createdAt: Instant(epochSeconds: 1_700_000_000 + id)
            ))
            rows[id] = spec.picks.enumerated().map { rank, pick in
                ReviewCandidateEntity(itemId: id, rank: rank, cardId: pick.0, cardLanguage: pick.1, similarity: pick.2)
            }
        }
        return (entities, rows)
    }

    /// A card-shaped picture standing in for the rectified crop: a tinted card with a lighter picture window.
    private static func writeCrop(to url: URL, tint: UIColor) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = CGSize(width: 252, height: 352)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            tint.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 1, alpha: 0.55).setFill()
            context.fill(CGRect(x: 22, y: 40, width: 208, height: 150))
            UIColor(white: 1, alpha: 0.25).setFill()
            context.fill(CGRect(x: 22, y: 210, width: 208, height: 100))
        }
        try? image.jpegData(compressionQuality: 0.85)?.write(to: url)
    }
}

enum PreviewReviewError: Error, Equatable {
    case itemGone(Int64)
    case noCandidate(Int64, Int)
    case failed(String)
}

/// The queue of an app whose services are not there (yet): always empty, so the screen shows "Nothing to review".
struct EmptyReviewRepository: ReviewRepository {
    func observeItems() -> AsyncStream<[ReviewItem]> { .stayingOpen([]) }
    func observeCount() -> AsyncStream<Int> { .stayingOpen(0) }
    func observeScanTarget() -> AsyncStream<CollectionEntity?> { .stayingOpen(nil) }
    func scanTargetUuid() async -> String? { nil }

    func confirm(
        itemId: Int64, rank: Int, finish: Finish, edition: Edition, condition: Condition, quantity: Int, targetUuid: String?
    ) async throws -> ConfirmedReview { throw PreviewReviewError.itemGone(itemId) }

    func undoConfirm(_ confirmed: ConfirmedReview) async throws -> Bool { false }
    func pickCard(itemId: Int64, cardId: String, language: String) async throws -> PickedCandidate? { nil }

    func saveDraft(
        itemId: Int64, rank: Int?, finish: Finish?, edition: Edition?, condition: Condition?, quantity: Int?
    ) async throws -> Bool { false }

    func skip(itemId: Int64) async throws -> Bool { false }
    func discard(itemId: Int64) async throws -> Bool { false }
}

private extension AsyncStream where Element: Sendable {
    /// Emits `value` and then stays open until the consumer stops, as a database observation does.
    static func stayingOpen(_ value: Element) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>.makeStream()
        continuation.yield(value)
        continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        return stream
    }
}
