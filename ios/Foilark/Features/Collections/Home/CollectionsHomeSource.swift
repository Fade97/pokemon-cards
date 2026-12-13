// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

/// What the Collections home reads and writes. Android hands `CollectionsViewModel` the `CollectionRepository`, the
/// `PriceRepository`, the `PriceHistoryRepository` and `ownPhotos`; this is the part of them the home uses, behind one
/// protocol, so the screen and its tests never see GRDB. The real source is `StoreCollectionsHomeSource`.
///
/// Streams emit the current value first and again after every change, as Room flows do; they end when the consumer
/// stops. The set completion and the owned languages are derived from `observeAllCopies` with `CollectionRules` (the
/// same rules as the DAO's SQL), so one copy list drives every number on the screen.
protocol CollectionsHomeSource: Sendable {
    /// Every owned copy with its card and set, newest first (`observeAllCopies`).
    func observeAllCopies() -> AsyncStream<[CopyWithCard]>
    /// Custom collections with their card counts (`observeCustomCollections`).
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]>
    /// Collection id → ids of the copies in it, for the binder covers (#172).
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]>
    /// Wanted prints, still wanted first (`observeWishlist`); the row's count is the ones not owned yet.
    func observeWishlist() -> AsyncStream<[WantedWithCard]>
    /// Every cached price by card id (`PriceRepository.observeAll`).
    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]>
    /// Uuids of the copies with an own photo (`ImageCache.observeCopiesWithPhoto`).
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>>
    /// Today in UTC, the day prices and their history are counted in (`PriceHistoryRepository.today`).
    func today() -> LocalDate
    /// Pro (#17): cached history rows from `from` on, by card id; empty without a history repository.
    func observeHistory(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]>
    /// Pro: fetches the history `cardIds` lack from `from` on. Nothing without a history repository.
    func refreshHistory(cardIds: Set<String>, from: LocalDate) async
    /// The Pro history behind the portfolio chart (#17); nil keeps the chart offline. Defaults to nil.
    var historyRepository: (any PriceHistoryRepository)? { get }
    /// Keeps the cached prices of owned cards fresh; the repository skips cards fetched in the last 12 hours.
    func refreshPrices(cardIds: Set<String>) async
    func createCollection(name: String, description: String?) async throws
    func removeFromWishlist(_ print: CardKey) async throws
}

/// `CollectionsHomeSource` over the FoilarkCore contracts. Prices, history and photos are optional: without them the
/// screen shows what Android shows before the first price arrives ("No prices yet", no weekly trend, catalog art).
extension CollectionsHomeSource {
    /// The Pro history behind the portfolio chart (#17); nil keeps the chart offline.
    var historyRepository: (any PriceHistoryRepository)? { nil }
}

struct StoreCollectionsHomeSource: CollectionsHomeSource {
    let store: any CollectionStore
    var prices: (any PriceRepository)? = nil
    var history: (any PriceHistoryRepository)? = nil
    var images: (any ImageCache)? = nil

    func observeAllCopies() -> AsyncStream<[CopyWithCard]> { store.observeAllCopies() }
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { store.observeCustomCollections() }
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { store.observeCollectionCopyIds() }
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { store.observeWishlist() }

    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]> {
        prices?.observeAll() ?? .stayingHome([:])
    }

    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> {
        images?.observeCopiesWithPhoto() ?? .stayingHome([])
    }

    var historyRepository: (any PriceHistoryRepository)? { history }

    func today() -> LocalDate { history?.today() ?? Instant.now().utcDate }

    func observeHistory(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]> {
        history?.observeAll(from: from) ?? .stayingHome([:])
    }

    func refreshHistory(cardIds: Set<String>, from: LocalDate) async {
        _ = await history?.refresh(cardIds: cardIds, from: from)
    }

    func refreshPrices(cardIds: Set<String>) async {
        _ = await prices?.refresh(cardIds: cardIds, force: false)
    }

    func createCollection(name: String, description: String?) async throws {
        _ = try await store.createCollection(name: name, description: description)
    }

    func removeFromWishlist(_ print: CardKey) async throws {
        try await store.removeFromWishlist(print)
    }
}

/// The source of a home whose services are not there (yet): an empty collection, so the screen shows Android's first-use
/// state ("Start with 10 cards" and the Scan button) with the wishlist row under it.
struct EmptyCollectionsHomeSource: CollectionsHomeSource {
    func observeAllCopies() -> AsyncStream<[CopyWithCard]> { .stayingHome([]) }
    func observeCustomCollections() -> AsyncStream<[CollectionSummary]> { .stayingHome([]) }
    func observeCollectionCopyIds() -> AsyncStream<[Int64: Set<Int64>]> { .stayingHome([:]) }
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { .stayingHome([]) }
    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]> { .stayingHome([:]) }
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> { .stayingHome([]) }
    func today() -> LocalDate { Instant.now().utcDate }
    func observeHistory(from: LocalDate) -> AsyncStream<[String: [PriceHistoryEntity]]> { .stayingHome([:]) }
    func refreshHistory(cardIds: Set<String>, from: LocalDate) async {}
    func refreshPrices(cardIds: Set<String>) async {}
    func createCollection(name: String, description: String?) async throws {}
    func removeFromWishlist(_ print: CardKey) async throws {}
}

extension AsyncStream where Element: Sendable {
    /// Emits `value` and then stays open until the consumer stops, as a Room flow does; a stream that finished would end
    /// the view model's observation.
    static func stayingHome(_ value: Element) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>.makeStream()
        continuation.yield(value)
        // The handler holds the continuation until the stream ends, so it is never released unfinished.
        continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        return stream
    }
}

// MARK: Resolving the source

private struct CollectionsHomeSourceKey: EnvironmentKey {
    static let defaultValue: (any CollectionsHomeSource)? = nil
}

extension EnvironmentValues {
    /// Overrides where the Collections home reads from (previews, tests). Unset, the screen asks `AppContainer`.
    var collectionsHomeSource: (any CollectionsHomeSource)? {
        get { self[CollectionsHomeSourceKey.self] }
        set { self[CollectionsHomeSourceKey.self] = newValue }
    }
}

extension AppContainer {
    /// The Collections home over the app's services: the collections service as a `CollectionStore`, and prices,
    /// history and photos where those services provide them. Nil until the platform layer provides the store, which
    /// shows the first-use state.
    var collectionsHomeSource: (any CollectionsHomeSource)? {
        guard let store = collections as? any CollectionStore else { return nil }
        return StoreCollectionsHomeSource(
            store: store,
            prices: prices as? any PriceRepository,
            history: prices as? any PriceHistoryRepository,
            images: images as? any ImageCache
        )
    }
}
