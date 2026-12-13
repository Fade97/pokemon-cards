// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/collections/WishlistScreen.kt` (route `collections/wishlist`). Replaced by the Collections feature.
struct WishlistView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        ComingSoonView(
            title: Text("wishlist_title"),
            links: [.init(label: "Card base1-4 (en)", route: .collectionsCard(cardId: "base1-4", language: "en"))],
            // "Find a card" promises the search field: Search from its start (#249).
            actions: [("Find a card", { router.navigateTopLevel(.search, fresh: true) })]
        )
    }
}
