// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// What the wishlist reads and writes of the collection (Android `WishlistViewModel` takes the whole
/// `CollectionRepository`): the wanted prints and removing one. The real one is `CollectionStoreWishlistStore`.
protocol WishlistStore: Sendable {
    /// Wanted prints, still wanted first, then the found ones (`WishlistRules.ordered`).
    func observeWishlist() -> AsyncStream<[WantedWithCard]>
    func removeFromWishlist(_ print: CardKey) async throws
}

/// `WishlistStore` over the FoilarkCore `CollectionStore`.
struct CollectionStoreWishlistStore: WishlistStore {
    let store: any CollectionStore

    func observeWishlist() -> AsyncStream<[WantedWithCard]> { store.observeWishlist() }
    func removeFromWishlist(_ print: CardKey) async throws { try await store.removeFromWishlist(print) }
}

private struct WishlistStoreKey: EnvironmentKey {
    static let defaultValue: (any WishlistStore)? = nil
}

extension EnvironmentValues {
    /// Overrides where the wishlist reads from (previews, tests). Unset, the screen asks `AppContainer`.
    var wishlistStore: (any WishlistStore)? {
        get { self[WishlistStoreKey.self] }
        set { self[WishlistStoreKey.self] = newValue }
    }
}

extension AppContainer {
    /// The wishlist's store from the collections slot, as the platform layer fills it; nil until it does.
    var wishlistStore: (any WishlistStore)? {
        (collections as? any CollectionStore).map { CollectionStoreWishlistStore(store: $0) }
    }
}
