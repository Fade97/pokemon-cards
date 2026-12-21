// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

/// What the card detail reads and writes of the collection: the card with its prints and copies, the custom
/// collections, the wishlist, and the copy writes of the copy sheet. Android hands `CardDetailViewModel` the whole
/// `CollectionRepository`; this is the part it uses, so previews and tests don't implement all of `CollectionStore`.
/// The real one is `CollectionStoreCardDetailStore`.
protocol CardDetailStore: Sendable {
    /// `CollectionRepository.observeCardDetail`: nil while neither the catalog nor a copy knows the card.
    func observeCardDetail(cardId: String, language: String) -> AsyncStream<CardDetail?>
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]>
    /// Copy id → names of the custom collections it is in.
    func observeMemberships() -> AsyncStream<[Int64: [String]]>
    /// Collection id → ids of the copies in it, for the copy sheet's collection choice.
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]>
    func observeWanted(_ print: CardKey) -> AsyncStream<Bool>
    func addToWishlist(_ print: CardKey) async throws
    func removeFromWishlist(_ print: CardKey) async throws
    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64
    func deleteCopy(id: Int64) async throws
    func createCollection(name: String, description: String?) async throws -> Int64
}

/// `CardDetailStore` over the FoilarkCore `CollectionStore`.
struct CollectionStoreCardDetailStore: CardDetailStore {
    let store: any CollectionStore

    func observeCardDetail(cardId: String, language: String) -> AsyncStream<CardDetail?> {
        let store = store
        return AsyncStream { continuation in
            let task = Task {
                // `combine(observePrints, observeCopiesOfCard).flatMapLatest { observeSet }`.
                let pairs = combineLatest(store.observePrints(cardId: cardId), store.observeCopiesOfCard(cardId: cardId))
                var setTask: Task<Void, Never>?
                for await (prints, copies) in pairs {
                    setTask?.cancel()
                    setTask = nil
                    guard let card = CollectionRules.cardDetailPrint(language: language, prints: prints, copies: copies) else {
                        continuation.yield(nil)
                        continue
                    }
                    // The set of a copy of that set when there is one, else the catalog's.
                    if let set = copies.first(where: { $0.set.id == card.setId })?.set {
                        continuation.yield(CardDetail(card: card, set: set, prints: prints, copies: copies))
                        continue
                    }
                    setTask = Task {
                        for await detail in store.observeSetDetail(setId: card.setId, languages: nil) {
                            if Task.isCancelled { return }
                            continuation.yield(CardDetail(card: card, set: detail?.set, prints: prints, copies: copies))
                        }
                    }
                }
                setTask?.cancel()
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { store.observeCustomCollections() }
    func observeMemberships() -> AsyncStream<[Int64: [String]]> { store.observeMemberships() }
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { store.observeCollectionCopyIds() }
    func observeWanted(_ print: CardKey) -> AsyncStream<Bool> { store.observeWanted(print) }
    func addToWishlist(_ print: CardKey) async throws { try await store.addToWishlist(print) }
    func removeFromWishlist(_ print: CardKey) async throws { try await store.removeFromWishlist(print) }

    func saveCopy(_ copy: OwnedCopyEntity, collectionIds: Set<Int64>) async throws -> Int64 {
        try await store.saveCopy(copy, collectionIds: collectionIds)
    }

    func deleteCopy(id: Int64) async throws { try await store.deleteCopy(id: id) }

    func createCollection(name: String, description: String?) async throws -> Int64 {
        try await store.createCollection(name: name, description: description)
    }
}

/// The services the card detail reads, each nil while `AppContainer` has none: no store shows "This card is not on
/// this device", no prices the offline error with Try again, no history the chart's offline note, no alert store no
/// alerts section, no image cache no own photos.
struct CardDetailServices: Sendable {
    var store: (any CardDetailStore)?
    var prices: (any PriceRepository)?
    var history: (any PriceHistoryRepository)?
    var alerts: (any PriceAlertStore)?
    var images: (any ImageCache)?
    /// Whether the system has not asked for the notification permission yet (`UNAuthorizationStatus.notDetermined`).
    var notificationsUndetermined: @Sendable () async -> Bool

    init(
        store: (any CardDetailStore)? = nil,
        prices: (any PriceRepository)? = nil,
        history: (any PriceHistoryRepository)? = nil,
        alerts: (any PriceAlertStore)? = nil,
        images: (any ImageCache)? = nil,
        notificationsUndetermined: @escaping @Sendable () async -> Bool = { false }
    ) {
        self.store = store
        self.prices = prices
        self.history = history
        self.alerts = alerts
        self.images = images
        self.notificationsUndetermined = notificationsUndetermined
    }
}

private struct CardDetailServicesKey: EnvironmentKey {
    static let defaultValue: CardDetailServices? = nil
}

extension EnvironmentValues {
    /// Overrides where the card detail reads from (previews, tests). Unset, the screen asks `AppContainer`.
    var cardDetailServices: CardDetailServices? {
        get { self[CardDetailServicesKey.self] }
        set { self[CardDetailServicesKey.self] = newValue }
    }
}

extension AppContainer {
    /// The card detail's services from the container's slots, as the platform layer fills them: the collections
    /// service as a `CollectionStore`, the prices service as the three price contracts, the images service as the
    /// `ImageCache`.
    var cardDetailServices: CardDetailServices {
        CardDetailServices(
            store: (collections as? any CollectionStore).map { CollectionStoreCardDetailStore(store: $0) },
            prices: prices as? any PriceRepository,
            history: prices as? any PriceHistoryRepository,
            alerts: prices as? any PriceAlertStore,
            images: images as? any ImageCache,
            notificationsUndetermined: { await AlertNotifications.undetermined() }
        )
    }
}

/// Kotlin `combine(a, b)`: the latest pair once both streams have a value, again after every value of either. Ends when
/// both end or the consumer stops.
private func combineLatest<A: Sendable, B: Sendable>(_ a: AsyncStream<A>, _ b: AsyncStream<B>) -> AsyncStream<(A, B)> {
    AsyncStream { continuation in
        let latest = LatestPair<A, B>()
        let task = Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await value in a {
                        if let pair = latest.setFirst(value) { continuation.yield(pair) }
                    }
                }
                group.addTask {
                    for await value in b {
                        if let pair = latest.setSecond(value) { continuation.yield(pair) }
                    }
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
    }
}

/// The latest values of two streams, guarded by a lock.
private final class LatestPair<A: Sendable, B: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var first: A?
    private var second: B?

    func setFirst(_ value: A) -> (A, B)? {
        lock.withLock {
            first = value
            return second.map { (value, $0) }
        }
    }

    func setSecond(_ value: B) -> (A, B)? {
        lock.withLock {
            second = value
            return first.map { ($0, value) }
        }
    }
}
