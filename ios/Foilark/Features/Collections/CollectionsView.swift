// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/collections/CollectionsScreen.kt` (route `collections/home`). Replaced by the Collections feature.
struct CollectionsView: View {
    var body: some View {
        ComingSoonView(
            title: Text("nav_collections"),
            links: [
                .init(label: "Set base1 (de, en)", route: .set(setId: "base1", languages: ["de", "en"])),
                .init(label: "All cards", route: .collection(id: AppRoute.allCards)),
                .init(label: "Wishlist", route: .wishlist),
                .init(label: "Card base1-4 (en)", route: .collectionsCard(cardId: "base1-4", language: "en")),
            ]
        )
    }
}
