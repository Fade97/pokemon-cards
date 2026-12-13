// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/collections/CollectionDetailScreen.kt` (route `collections/collection/{collectionId}`).
/// Replaced by the Collections feature.
struct CollectionDetailView: View {
    /// A collection row id, or `AppRoute.allCards`.
    let collectionId: Int64

    var body: some View {
        ComingSoonView(
            title: collectionId == AppRoute.allCards ? Text("collections_all_cards") : Text(verbatim: "Collection"),
            parameters: [("collectionId", String(collectionId))],
            links: [.init(label: "Card base1-4 (en)", route: .collectionsCard(cardId: "base1-4", language: "en"))]
        )
    }
}
