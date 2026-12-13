// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The wishlist (route `collections/wishlist`, #134): wanted prints with their "You own it now" state, Remove, a tap
/// opens the card, and "Find a card" for an empty list. Port of `ui/collections/WishlistScreen.kt`; the screen itself
/// is `WishlistScreen`.
struct WishlistView: View {
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.wishlistStore) private var environmentStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WishlistHost(
            store: environmentStore ?? container?.wishlistStore,
            onBack: {
                if router?.popBack() != true { dismiss() }
            },
            onOpenCard: { cardId, language in
                router?.navigate(.collectionsCard(cardId: cardId, language: language))
            },
            // "Find a card" promises the search field: Search from its start (#249).
            onFindCard: { router?.navigateTopLevel(.search, fresh: true) }
        )
        // The services arrive after the first frame: a screen built for the old ones starts over.
        .id(container?.collections.map { ObjectIdentifier($0) })
    }
}

/// Owns the view model.
private struct WishlistHost: View {
    @State private var model: WishlistViewModel
    private let onBack: () -> Void
    private let onOpenCard: (String, String) -> Void
    private let onFindCard: () -> Void

    init(
        store: (any WishlistStore)?,
        onBack: @escaping () -> Void,
        onOpenCard: @escaping (String, String) -> Void,
        onFindCard: @escaping () -> Void
    ) {
        _model = State(initialValue: WishlistViewModel(store: store))
        self.onBack = onBack
        self.onOpenCard = onOpenCard
        self.onFindCard = onFindCard
    }

    var body: some View {
        WishlistScreen(model: model, onBack: onBack, onOpenCard: onOpenCard, onFindCard: onFindCard)
            .task { await model.run() }
            // The Pearl bar is drawn by the scaffold.
            .toolbar(.hidden, for: .navigationBar)
    }
}
