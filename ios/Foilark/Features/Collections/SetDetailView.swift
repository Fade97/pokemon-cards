// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Stub for `ui/collections/SetDetailScreen.kt` (route `collections/set/{setId}?languages={languages}`).
/// Replaced by the Collections feature.
struct SetDetailView: View {
    let setId: String
    /// Languages chosen on Collections (#218), sorted; empty for all.
    let languages: [String]

    var body: some View {
        ComingSoonView(
            title: Text(verbatim: setId),
            parameters: [("setId", setId), ("languages", languages.joined(separator: ","))],
            links: [.init(label: "Card \(setId)-1 (en)", route: .collectionsCard(cardId: "\(setId)-1", language: "en"))]
        )
    }
}
