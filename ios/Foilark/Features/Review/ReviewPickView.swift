// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for Review's "Find the card" (#129): Android shows `SearchScreen` as a picker on route
/// `review/pick/{itemId}?query={query}`. The pick goes back with `AppRouter.returnPickedCard`. Replaced by the Review
/// feature.
struct ReviewPickView: View {
    let itemId: Int64
    let query: String
    @Environment(AppRouter.self) private var router

    var body: some View {
        ComingSoonView(
            title: Text("review_find_title"),
            parameters: [("itemId", String(itemId)), ("query", query)],
            actions: [("Pick base1-4 (en)", {
                router.returnPickedCard(PickedCard(itemId: itemId, cardId: "base1-4", language: "en"))
            })]
        )
    }
}
