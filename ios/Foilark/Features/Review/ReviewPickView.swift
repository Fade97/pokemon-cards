// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Review's "Find the card" (#129): the search screen as a picker for review item `itemId`, prefilled with the number
/// read from the scan (Android `composable(REVIEW_PICK_ROUTE)`: `SearchScreen` with `onBack` and the title "Find the
/// card"). A tap on a result hands the card back to Review with `AppRouter.returnPickedCard` and closes the picker.
struct ReviewPickView: View {
    let itemId: Int64
    let query: String
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        SearchView(
            initialQuery: query,
            title: String(localized: "review_find_title"),
            onBack: { router?.popBack() },
            onOpenCard: { cardId, language in
                router?.returnPickedCard(PickedCard(itemId: itemId, cardId: cardId, language: language))
            }
        )
    }
}
