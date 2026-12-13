// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/review/ReviewScreen.kt` (route `review`). Replaced by the Review feature, which consumes
/// `AppRouter.pickedCard` (the card chosen in "Find the card") and sets it back to nil.
struct ReviewView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        ComingSoonView(
            title: Text("review_title"),
            parameters: parameters,
            links: [.init(label: "Find the card", route: .reviewPick(itemId: 1, query: "25/102"))]
        )
    }

    private var parameters: [(name: String, value: String)] {
        guard let picked = router.pickedCard else { return [] }
        return [(name: "pickedCard", value: "\(picked.itemId) → \(picked.cardId) (\(picked.language))")]
    }
}
