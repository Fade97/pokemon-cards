// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The checks of the collection sheet (android `ui/collections/CollectionSheet.kt`): names, duplicates (#221) and the
/// cover pick (#172).
final class CollectionSheetTests: XCTestCase {
    func testBinderNameKeyIgnoresCaseAndOuterSpaces() {
        XCTAssertEqual(binderNameKey("  Trade Binder "), "trade binder")
        XCTAssertEqual(binderNameKey("TRADE BINDER"), binderNameKey("trade binder"))
        XCTAssertNotEqual(binderNameKey("Trade  binder"), binderNameKey("Trade binder"), "inner spaces still count")
        XCTAssertEqual(binderNameKey("\n"), "")
    }

    func testCreateStaysDisabledWithoutAName() {
        var draft = CollectionDraft(name: "", description: "")
        XCTAssertFalse(draft.canSave)
        draft.name = "   "
        XCTAssertFalse(draft.canSave)
        draft.name = "Fire binder"
        XCTAssertTrue(draft.canSave)
    }

    func testANameAnotherBinderHasCannotBeSaved() {
        let taken: Set<String> = [binderNameKey("Trade binder")]
        var draft = CollectionDraft(name: "trade BINDER ", description: "", takenNames: taken)
        XCTAssertTrue(draft.taken)
        XCTAssertFalse(draft.canSave)
        draft.name = "Trade binder 2"
        XCTAssertFalse(draft.taken)
        XCTAssertTrue(draft.canSave)
    }

    func testKeepingTheOwnNameIsFineBecauseItIsNotInTheTakenSet() {
        // The caller passes the other binders' names only, so a rename that keeps the name saves.
        let draft = CollectionDraft(name: "Trade binder", description: "", takenNames: [binderNameKey("Fire binder")])
        XCTAssertTrue(draft.canSave)
    }

    func testTheSavedNameAndDescriptionAreTrimmedAndABlankDescriptionIsNone() {
        var draft = CollectionDraft(name: "  Fire binder  ", description: "  ")
        XCTAssertEqual(draft.savedName, "Fire binder")
        XCTAssertNil(draft.savedDescription)
        draft.description = " Everything red\n"
        XCTAssertEqual(draft.savedDescription, "Everything red")
    }

    func testAStaleCoverPickSavesAsAutomatic() {
        var draft = CollectionDraft(name: "A", description: "", coverUuid: "c-9", coverChoiceUuids: ["c-1", "c-2"])
        XCTAssertNil(draft.savedCoverUuid, "the pick is no longer in the binder")
        draft.coverUuid = "c-2"
        XCTAssertEqual(draft.savedCoverUuid, "c-2")
        draft.coverUuid = nil
        XCTAssertNil(draft.savedCoverUuid)
    }

    func testCoverLabelIsNumberOfTotalAndName() {
        let cover = SheetFixtures.coverChoices[0]
        XCTAssertEqual(coverLabel(cover), "006/165 Charizard ex")
    }

    func testCoverLabelWithoutAPrintedTotalOrNameIsJustTheNumber() {
        var cover = SheetFixtures.coverChoices[0]
        cover.set.printedTotal = 0
        cover.card.name = ""
        XCTAssertEqual(coverLabel(cover), "006")
    }
}
