// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// What the host currently shows; the id makes every request a new sheet, so reopening the same copy starts clean.
private struct PresentedCopySheet: Identifiable {
    let id = UUID()
    let request: CopySheetRequest
}

@MainActor
@Observable
private final class CopySheetHostModel {
    var presented: PresentedCopySheet?
}

/// Puts a `CopySheetPresenter` into the environment and shows the copy sheet for the requests it gets, as a `.sheet`
/// over the view it is applied to (`.copySheetHost()` once, at the app root). The card detail, the scan screen and
/// the collection detail ask for a sheet with `copySheetPresenter.present(request)` and need no sheet state of their own.
struct CopySheetHost: ViewModifier {
    @State private var host = CopySheetHostModel()

    func body(content: Content) -> some View {
        let model = host
        content
            .environment(\.copySheetPresenter, CopySheetPresenter { request in
                model.presented = PresentedCopySheet(request: request)
            })
            .sheet(item: Bindable(model).presented) { presented in
                CopySheet(request: presented.request) { model.presented = nil }
                    .escapeDismisses()
            }
    }
}

extension View {
    /// Lets the screens below open the copy sheet (`EnvironmentValues.copySheetPresenter`).
    func copySheetHost() -> some View {
        modifier(CopySheetHost())
    }
}
