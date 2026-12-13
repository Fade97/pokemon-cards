// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The set share request on screen; a new id per request, so sharing again opens a fresh sheet.
private struct ShownSetShare: Identifiable {
    let id = UUID()
    let setId: String
    let languages: [String]
}

@MainActor
@Observable
private final class SetShareHostModel {
    var shown: ShownSetShare?
}

/// Puts the set screen's share entry point (`EnvironmentValues.setDetailShare`, Android's Share action and the
/// milestone's "Share certificate") into the environment and shows the `SetShareSheet` for it. Apply once, at the app
/// root, next to `.copySheetHost()` and `.cardViewerHost()`.
struct SetShareHost: ViewModifier {
    @State private var host = SetShareHostModel()

    func body(content: Content) -> some View {
        let model = host
        content
            .environment(\.setDetailShare, { share in
                model.shown = ShownSetShare(setId: share.detail.set.id, languages: share.languageCodes)
            })
            .sheet(item: Bindable(model).shown) { shown in
                SetShareSheet(setId: shown.setId, languages: shown.languages) { model.shown = nil }
                    .escapeDismisses()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Pearl.background)
                    .presentationCornerRadius(PearlShapes.extraLarge)
            }
    }
}

extension View {
    /// Lets the set screen open the share sheet (#170).
    func setShareHost() -> some View {
        modifier(SetShareHost())
    }
}
