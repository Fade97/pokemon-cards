// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import SwiftUI

/// What the set detail screen reads. Android hands `SetDetailViewModel` the `CollectionRepository`, the own-photo flow
/// and the `PriceRepository`; this is the same set behind one protocol, so the screen and its tests never see GRDB.
/// The real source is `StoreSetDetailSource`; previews and tests use `MemorySetDetailSource`.
protocol SetDetailSource: Sendable {
    /// One set's grid in `languages` (nil = all); nil while the set is unknown. `CollectionStore.observeSetDetail`.
    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?>

    /// Wanted prints, still wanted first (`CollectionStore.observeWishlist`).
    func observeWishlist() -> AsyncStream<[WantedWithCard]>

    /// Every cached price, grouped by card id (`PriceRepository.observeAll`).
    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]>

    /// Uuids of the copies that have an own photo (`ImageCache.observeCopiesWithPhoto`).
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>>

    /// Every owned copy, read once: what the first milestone check marks as already celebrated.
    func allCopies() async -> [CopyWithCard]
}

/// `SetDetailSource` over the FoilarkCore contracts. Prices and photos are optional: without them the set shows no
/// value and no own photos instead of failing.
struct StoreSetDetailSource: SetDetailSource {
    let store: any CollectionStore
    var prices: (any PriceRepository)?
    var images: (any ImageCache)?

    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?> {
        store.observeSetDetail(setId: setId, languages: languages)
    }

    func observeWishlist() -> AsyncStream<[WantedWithCard]> {
        store.observeWishlist()
    }

    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]> {
        prices?.observeAll() ?? .holding([:])
    }

    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> {
        images?.observeCopiesWithPhoto() ?? .holding([])
    }

    func allCopies() async -> [CopyWithCard] {
        for await copies in store.observeAllCopies() { return copies }
        return []
    }
}

/// The source of a screen whose services are not there (yet): the set is unknown, which the screen says.
struct NoSetDetailSource: SetDetailSource {
    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?> { .holding(nil) }
    func observeWishlist() -> AsyncStream<[WantedWithCard]> { .holding([]) }
    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]> { .holding([:]) }
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> { .holding([]) }
    func allCopies() async -> [CopyWithCard] { [] }
}

extension AsyncStream where Element: Sendable {
    /// Emits `value` and then stays open until the consumer stops, as a Room flow does. A stream that finished would
    /// end the view model's observation.
    static func holding(_ value: Element) -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream<Element>.makeStream()
        continuation.yield(value)
        // The handler holds the continuation until the stream ends, so it is never released unfinished.
        continuation.onTermination = { _ in withExtendedLifetime(continuation) {} }
        return stream
    }
}

// MARK: - In memory

/// Values that change over time, observed as streams: the current value first, then every `send`. A tiny stand-in for
/// the database observation the real source gets from GRDB.
final class SetDetailFeed<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Value
    private var observers: [UUID: AsyncStream<Value>.Continuation] = [:]

    init(_ value: Value) {
        current = value
    }

    var value: Value { lock.withLock { current } }

    func send(_ value: Value) {
        let receivers = lock.withLock { () -> [AsyncStream<Value>.Continuation] in
            current = value
            return Array(observers.values)
        }
        for receiver in receivers { receiver.yield(value) }
    }

    func observe() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream<Value>.makeStream()
        let id = UUID()
        let now = lock.withLock { () -> Value in
            observers[id] = continuation
            return current
        }
        continuation.yield(now)
        continuation.onTermination = { [weak self] _ in
            self?.lock.withLock { self?.observers[id] = nil }
        }
        return stream
    }
}

/// The catalog and the user's rows a `MemorySetDetailSource` serves.
struct SetDetailLibrary: Sendable {
    var sets: [CardSetEntity] = []
    var cards: [CardEntity] = []
    var copies: [CopyWithCard] = []
    var wanted: [WantedWithCard] = []
    var prices: [String: [CachedPriceEntity]] = [:]
    var photos: Set<String> = []
}

/// A source over a `SetDetailLibrary` in memory, for SwiftUI previews, the screenshot tests and view model tests.
/// It builds the grid with the real `SetDetail(set:catalogCards:copies:languages:)`, so a filter and the secret-rare
/// rule behave as in the app. `update` changes the library and every open stream emits again.
final class MemorySetDetailSource: SetDetailSource, @unchecked Sendable {
    private let feed: SetDetailFeed<SetDetailLibrary>

    init(_ library: SetDetailLibrary) {
        feed = SetDetailFeed(library)
    }

    var library: SetDetailLibrary { feed.value }

    func update(_ change: (inout SetDetailLibrary) -> Void) {
        var next = feed.value
        change(&next)
        feed.send(next)
    }

    func observeSetDetail(setId: String, languages: Set<String>?) -> AsyncStream<SetDetail?> {
        map { library in
            guard let set = library.sets.first(where: { $0.id == setId }) else { return nil }
            return SetDetail(
                set: set,
                catalogCards: library.cards.filter { $0.setId == setId },
                copies: library.copies.filter { $0.card.setId == setId },
                languages: languages
            )
        }
    }

    func observeWishlist() -> AsyncStream<[WantedWithCard]> { map { $0.wanted } }
    func observePrices() -> AsyncStream<[String: [CachedPriceEntity]]> { map { $0.prices } }
    func observeCopiesWithPhoto() -> AsyncStream<Set<String>> { map { $0.photos } }
    func allCopies() async -> [CopyWithCard] { feed.value.copies }

    private func map<T: Sendable>(_ transform: @escaping @Sendable (SetDetailLibrary) -> T) -> AsyncStream<T> {
        let upstream = feed.observe()
        let (stream, continuation) = AsyncStream<T>.makeStream()
        let task = Task {
            for await library in upstream { continuation.yield(transform(library)) }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}

// MARK: - Resolving the source

private struct SetDetailSourceKey: EnvironmentKey {
    static let defaultValue: (any SetDetailSource)? = nil
}

extension EnvironmentValues {
    /// Overrides where the set detail screen reads from (previews, tests). Unset, the screen asks `AppContainer`.
    var setDetailSource: (any SetDetailSource)? {
        get { self[SetDetailSourceKey.self] }
        set { self[SetDetailSourceKey.self] = newValue }
    }
}

extension AppContainer {
    /// The set detail source of the app: the collections service as a `CollectionStore`, with the prices and image
    /// services when they exist. Nil until the platform layer provides the collections service.
    var setDetailSource: (any SetDetailSource)? {
        guard let store = collections as? any CollectionStore else { return nil }
        return StoreSetDetailSource(
            store: store,
            prices: prices as? any PriceRepository,
            images: images as? any ImageCache
        )
    }
}

// MARK: - Sharing

private struct SetDetailShareKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (SetDetailShare) -> Void)? = nil
}

extension EnvironmentValues {
    /// The share entry point of the set screen (Android's Share action and the milestone's "Share certificate"). The
    /// set-share feature sets it; without one the screen shows neither.
    var setDetailShare: (@MainActor @Sendable (SetDetailShare) -> Void)? {
        get { self[SetDetailShareKey.self] }
        set { self[SetDetailShareKey.self] = newValue }
    }
}
