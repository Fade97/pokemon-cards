// SPDX-License-Identifier: GPL-3.0-or-later
import Observation
import SwiftUI

/*
 * The card viewer behind the card detail's `CardViewerPresenter` (CardDetailPresenters.swift): the detail asks with a
 * `CardViewerRequest`, `.cardViewerHost()` at the app root shows it full screen.
 */

extension FoilFinish {
    /// The light for the finish the card detail picked (`DetailImages.officialFoil`).
    init(_ foil: CardDetailFoil) {
        switch foil {
        case .holo: self = .holo
        case .reverseHolo: self = .reverseHolo
        }
    }
}

extension CardViewerPage {
    /// A page from the card detail's request.
    init(_ image: CardViewerImage) {
        self.init(
            source: image.source,
            label: image.label,
            description: image.description,
            key: image.key,
            ownPhoto: image.ownPhoto,
            foil: image.foil.map(FoilFinish.init)
        )
    }
}

extension CardViewer {
    /// The viewer for a card detail's request, opening on its `initialPage`.
    init(request: CardViewerRequest, onDismiss: @escaping () -> Void) {
        self.init(images: request.images.map(CardViewerPage.init), initialPage: request.initialPage, onDismiss: onDismiss)
    }
}

/// The request on screen, with an identity for `fullScreenCover(item:)`: asking again opens a fresh viewer.
struct CardViewerShown: Identifiable {
    let id = UUID()
    let request: CardViewerRequest
}

/// Which request the host shows. A main-actor class, so the presenter's sendable closure can hold it.
@MainActor
@Observable
final class CardViewerHostModel {
    var shown: CardViewerShown?

    func present(_ request: CardViewerRequest) {
        guard !request.images.isEmpty else { return }
        shown = CardViewerShown(request: request)
    }
}

/// Installs the `CardViewerPresenter` and presents the viewer full screen over everything below it.
struct CardViewerHostModifier: ViewModifier {
    @State private var model = CardViewerHostModel()

    func body(content: Content) -> some View {
        let model = model
        content
            .environment(\.cardViewerPresenter, CardViewerPresenter { request in model.present(request) })
            .fullScreenCover(item: Bindable(model).shown) { shown in
                CardViewer(request: shown.request) {
                    // The swipe down already slid the card away: close without the cover's own slide.
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { model.shown = nil }
                }
                // The screen below shows through while the card is dragged down (the backdrop fades).
                .presentationBackground(.clear)
            }
    }
}

extension View {
    /// Lets screens below open the full-screen card viewer through `\.cardViewerPresenter` (#166). Apply it once, at the
    /// app root.
    func cardViewerHost() -> some View {
        modifier(CardViewerHostModifier())
    }
}
