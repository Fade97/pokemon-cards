// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/*
 * The two screens the card detail opens but does not own: the full-screen card viewer with its foil light and zoom
 * (Android `CardViewer`) and the copy sheet (Android `CopySheet`). Their features put a presenter into the environment;
 * without one, the art and the copy rows do nothing when tapped.
 */

/// One page of the card viewer (Android `CardViewerImage`): what to show, its name in the viewer's header and what
/// VoiceOver says for it.
struct CardViewerImage: Sendable, Hashable {
    var source: CardImageSource
    var label: String
    var description: String
    /// Stable per page, e.g. `photo:<uuid>`.
    var key: String
    /// The simulated tilt light over the official art (#167); never on an own photo.
    var foil: CardDetailFoil?
    var ownPhoto: Bool
}

/// What the card detail asks the viewer to show: its pages and the one to open on.
struct CardViewerRequest: Sendable, Hashable {
    var images: [CardViewerImage]
    var initialPage: Int
}

/// Opens the full-screen card viewer (#166). The viewer feature sets it with `.environment(\.cardViewerPresenter, …)`.
struct CardViewerPresenter: Sendable {
    let present: @MainActor @Sendable (CardViewerRequest) -> Void

    init(present: @escaping @MainActor @Sendable (CardViewerRequest) -> Void) {
        self.present = present
    }
}

/// What the card detail hands the copy sheet (Android `CopySheet`'s parameters): the copy to edit (id 0 for a new
/// one), the card's prints for the language choice, the custom collections with the ones the copy is in, and what
/// saving, deleting and the copy's own photo do.
struct CopySheetRequest {
    /// "003 Venusaur ex, 151".
    var title: String
    var copy: OwnedCopyEntity
    var prints: [CardEntity]
    var collections: [CollectionSummary]
    var initialCollectionIds: Set<Int64>
    /// Stores the copy; the sheet waits for it and stays open with the error when it throws (review d5b).
    var onSave: @MainActor (OwnedCopyEntity, Set<Int64>) async throws -> Void
    /// Nil for a copy not stored yet. Awaited like `onSave`.
    var onDelete: (@MainActor () async throws -> Void)?
    var onCreateCollection: @MainActor (_ name: String, _ description: String?) -> Void
    /// The copy's own photo (#166); nil for a new copy: photos belong to saved copies only, so a cancelled new copy
    /// leaves no file behind.
    var photo: CopyPhotoActions?
}

/// The own-photo row of the copy sheet (Android `OwnPhotoField`): whether the copy has a photo, viewing it full
/// screen, storing a picked one (JPEG bytes), removing it.
struct CopyPhotoActions {
    var hasPhoto: Bool
    var onView: @MainActor () -> Void
    var onPick: @MainActor (Data) -> Void
    var onRemove: @MainActor () -> Void
}

/// Opens the copy sheet. The copy sheet feature sets it with `.environment(\.copySheetPresenter, …)`.
struct CopySheetPresenter: Sendable {
    let present: @MainActor @Sendable (CopySheetRequest) -> Void

    init(present: @escaping @MainActor @Sendable (CopySheetRequest) -> Void) {
        self.present = present
    }
}

private struct CardViewerPresenterKey: EnvironmentKey {
    static let defaultValue: CardViewerPresenter? = nil
}

private struct CopySheetPresenterKey: EnvironmentKey {
    static let defaultValue: CopySheetPresenter? = nil
}

extension EnvironmentValues {
    /// How the card detail opens the card viewer; nil until the viewer feature provides it.
    var cardViewerPresenter: CardViewerPresenter? {
        get { self[CardViewerPresenterKey.self] }
        set { self[CardViewerPresenterKey.self] = newValue }
    }

    /// How the card detail opens the copy sheet; nil until the copy sheet feature provides it.
    var copySheetPresenter: CopySheetPresenter? {
        get { self[CopySheetPresenterKey.self] }
        set { self[CopySheetPresenterKey.self] = newValue }
    }
}
