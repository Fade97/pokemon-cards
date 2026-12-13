// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/collections/CardDetailScreen.kt` (routes `collections/card/{cardId}/{language}` and
/// `search/card/{cardId}/{language}`, and the deep link `foilark://card/{cardId}/{language}`). Replaced by the card
/// detail feature.
struct CardDetailView: View {
    let cardId: String
    let language: String

    var body: some View {
        ComingSoonView(
            title: Text(verbatim: cardId),
            parameters: [("cardId", cardId), ("language", language)]
        )
    }
}
