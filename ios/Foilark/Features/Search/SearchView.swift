// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/search/SearchScreen.kt` (route `search/home`). Replaced by the Search feature.
struct SearchView: View {
    var body: some View {
        ComingSoonView(
            title: Text("nav_search"),
            links: [.init(label: "Card base1-4 (en)", route: .searchCard(cardId: "base1-4", language: "en"))]
        )
    }
}
