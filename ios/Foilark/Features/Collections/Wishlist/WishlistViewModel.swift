// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import Observation

/// The wishlist (#134). Port of `WishlistViewModel` in `ui/collections/WishlistScreen.kt`: the wanted prints, nil while
/// they load; removing one takes it off the list without touching any copy.
///
/// `run()` observes the list for as long as the screen is on; the screen starts it with `.task`.
@MainActor
@Observable
final class WishlistViewModel {
    /// The wanted prints, still wanted first; nil while the list loads.
    private(set) var entries: [WantedWithCard]?

    @ObservationIgnored private let store: (any WishlistStore)?

    /// Without a store (the services are not there) the list is empty.
    init(store: (any WishlistStore)?) {
        self.store = store
    }

    func run() async {
        guard let store else {
            entries = []
            return
        }
        for await list in store.observeWishlist() {
            if Task.isCancelled { return }
            entries = list
        }
    }

    /// `remove`: takes the print off the wishlist; the list follows the database.
    func remove(_ entry: WantedWithCard) {
        guard let store else { return }
        let print = entry.card.key
        Task { try? await store.removeFromWishlist(print) }
    }
}
