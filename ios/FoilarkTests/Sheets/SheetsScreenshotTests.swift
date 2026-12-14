// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import XCTest

@testable import Foilark

/// Renders the copy sheet and the collection sheet in light and dark, at a large text size and on an iPad, to compare
/// with the sheet parts of `design/screenshots/pearl-101/light-2-card-sheets.png`, `dark-2-detail-sheets.png` and
/// `font20-stacked-copies.png`. The folder is `$FOILARK_SHOTS_DIR` (CI passes `TEST_RUNNER_FOILARK_SHOTS_DIR`).
@MainActor
final class SheetsScreenshotTests: XCTestCase {
    /// The currency is fixed, so the shots do not depend on the CI machine's region.
    private func model(_ copy: OwnedCopyEntity, collections: Set<Int64> = [], edit: (CopySheetModel) -> Void = { _ in }) -> CopySheetModel {
        let model = CopySheetModel(copy: copy, initialCollections: collections, locale: Locale(identifier: "en_US"), localCurrency: "USD")
        edit(model)
        return model
    }

    private func copySheet(
        _ model: CopySheetModel, collections: [CollectionSummary] = SheetFixtures.collections,
        photo: CopyPhotoActions? = nil, deletable: Bool = true
    ) -> some View {
        SheetPreviewFrame {
            CopySheet(
                model: model, title: "Venusaur ex · 003/165", prints: SheetFixtures.prints, collections: collections,
                photo: photo, onDelete: deletable ? { @MainActor in } : nil, onCreateCollection: { _, _ in }
            )
        }
    }

    // MARK: Copy sheet

    /// "Edit copy" with a change made: the note above the buttons (light-2-card-sheets, second panel).
    func testRenderCopySheetEditLight() throws {
        let model = model(SheetFixtures.savedCopy(), collections: [2]) { $0.incrementQuantity() }
        try Shots.render("copy-sheet-edit-light", scheme: .light) { copySheet(model) }
    }

    func testRenderCopySheetEditDark() throws {
        let model = model(SheetFixtures.savedCopy(), collections: [2, 3]) { $0.setFinish(.reverseHolo) }
        let photo = CopyPhotoActions(hasPhoto: true, onView: {}, onPick: { _ in }, onRemove: {})
        try Shots.render("copy-sheet-edit-dark", scheme: .dark) { copySheet(model, photo: photo) }
    }

    /// A new copy: "Add copy", no delete, no photo, no note.
    func testRenderCopySheetNewLight() throws {
        let model = model(SheetFixtures.newCopy())
        try Shots.render("copy-sheet-new-light", scheme: .light) { copySheet(model, deletable: false) }
    }

    /// Graded: grader chips and the grade field instead of the condition.
    func testRenderCopySheetGradedDark() throws {
        let model = model(SheetFixtures.gradedCopy(), collections: [3]) { $0.setGrader(.cgc) }
        let photo = CopyPhotoActions(hasPhoto: false, onView: {}, onPick: { _ in }, onRemove: {})
        try Shots.render("copy-sheet-graded-dark", scheme: .dark) { copySheet(model, photo: photo) }
    }

    /// A graded copy still without its grade, and a price that does not parse: Save is off, the price field red.
    func testRenderCopySheetInvalidLight() throws {
        let model = model(SheetFixtures.newCopy()) {
            $0.setGraded(true)
            $0.setPriceText("12,5x")
        }
        try Shots.render("copy-sheet-invalid-light", scheme: .light) { copySheet(model, deletable: false) }
    }

    /// At the largest text sizes the quantity row, the price row and the buttons stack (font20-stacked-copies).
    func testRenderCopySheetLargeText() throws {
        let model = model(SheetFixtures.savedCopy(), collections: [2]) { $0.incrementQuantity() }
        try Shots.render("copy-sheet-xxl-light", scheme: .light, textSize: .accessibility2) { copySheet(model) }
    }

    func testRenderCopySheetIPad() throws {
        let model = model(SheetFixtures.savedCopy(), collections: [2])
        try Shots.render("copy-sheet-ipad-light", scheme: .light, device: .iPad) {
            copySheet(model).frame(width: 540).frame(maxWidth: .infinity)
        }
    }

    // MARK: Collection sheet

    private func collectionSheet(_ mode: CollectionSheet.Mode, taken: Set<String> = []) -> some View {
        SheetPreviewFrame { CollectionSheet(mode: mode, takenNames: taken, onDelete: {}) }
    }

    func testRenderCollectionSheetCreateLight() throws {
        try Shots.render("collection-sheet-create-light", scheme: .light) { collectionSheet(.create) }
    }

    /// Rename with the cover picker and its Automatic choice selected (light-2-card-sheets, third panel).
    func testRenderCollectionSheetRenameLight() throws {
        let cover = CollectionCoverChoices(
            automatic: SheetFixtures.coverChoices[0], choices: SheetFixtures.coverChoices, selectedUuid: nil
        )
        try Shots.render("collection-sheet-rename-light", scheme: .light) {
            collectionSheet(.rename(SheetFixtures.tradeBinder, cover: cover))
        }
    }

    func testRenderCollectionSheetRenameDark() throws {
        let cover = CollectionCoverChoices(
            automatic: SheetFixtures.coverChoices[0], choices: SheetFixtures.coverChoices, selectedUuid: "c-3"
        )
        try Shots.render("collection-sheet-rename-dark", scheme: .dark) {
            collectionSheet(.rename(SheetFixtures.tradeBinder, cover: cover))
        }
    }

    /// Typing a name another binder has: the field turns red and Save is off (#221).
    func testRenderCollectionSheetNameTakenDark() throws {
        let taken: Set<String> = [binderNameKey("Trade binder")]
        try Shots.render("collection-sheet-taken-dark", scheme: .dark) {
            collectionSheet(.rename(SheetFixtures.tradeBinder), taken: taken)
        }
    }

    func testRenderCollectionSheetAddToLight() throws {
        try Shots.render("collection-sheet-addto-light", scheme: .light) {
            collectionSheet(.addTo(collections: SheetFixtures.collections, selected: [3]))
        }
    }

    func testRenderCollectionSheetLargeText() throws {
        let cover = CollectionCoverChoices(
            automatic: SheetFixtures.coverChoices[0], choices: SheetFixtures.coverChoices, selectedUuid: nil
        )
        try Shots.render("collection-sheet-xxl-light", scheme: .light, textSize: .accessibility2) {
            collectionSheet(.rename(SheetFixtures.tradeBinder, cover: cover))
        }
    }

    func testRenderCollectionSheetIPad() throws {
        try Shots.render("collection-sheet-ipad-light", scheme: .light, device: .iPad) {
            collectionSheet(.create).frame(width: 540).frame(maxWidth: .infinity)
        }
    }
}
