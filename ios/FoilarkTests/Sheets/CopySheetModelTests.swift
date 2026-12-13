// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// The rules of the copy sheet (android `ui/collections/CopySheet.kt`): the quantity floor, Graded swapping condition
/// for grader and grade, the price and grade checks that enable Save, the "changed" note, and what Save hands over.
@MainActor
final class CopySheetModelTests: XCTestCase {
    private let de = Locale(identifier: "de_DE")
    private let us = Locale(identifier: "en_US")

    private func make(
        _ copy: OwnedCopyEntity = SheetFixtures.savedCopy(), collections: Set<Int64> = [], locale: Locale? = nil
    ) -> CopySheetModel {
        CopySheetModel(copy: copy, initialCollections: collections, locale: locale ?? us, localCurrency: "EUR")
    }

    // MARK: Quantity

    func testQuantityNeverGoesBelowOne() {
        let model = make(SheetFixtures.newCopy())
        XCTAssertEqual(model.draft.quantity, 1)
        XCTAssertFalse(model.canDecrement)
        model.decrementQuantity()
        XCTAssertEqual(model.draft.quantity, 1)
        model.incrementQuantity()
        model.incrementQuantity()
        XCTAssertEqual(model.draft.quantity, 3)
        XCTAssertTrue(model.canDecrement)
        model.decrementQuantity()
        XCTAssertEqual(model.draft.quantity, 2)
    }

    // MARK: Graded

    func testTurningGradedOnPicksPsaAndDropsTheCondition() {
        let model = make()
        model.setGraded(true)
        XCTAssertTrue(model.isGraded)
        XCTAssertEqual(model.draft.grader, .psa)
        XCTAssertNil(model.draft.condition)
    }

    func testTurningGradedOffGoesBackToNearMintWithoutGrade() {
        let model = make(SheetFixtures.gradedCopy())
        XCTAssertTrue(model.isGraded)
        model.setGraded(false)
        XCTAssertFalse(model.isGraded)
        XCTAssertNil(model.draft.grader)
        XCTAssertNil(model.draft.grade)
        XCTAssertEqual(model.draft.condition, .nearMint)
    }

    func testAGradedCopyNeedsAGradeToSave() {
        let model = make()
        model.setGraded(true)
        XCTAssertFalse(model.gradeValid)
        XCTAssertFalse(model.canSave)
        model.setGrade("   ")
        XCTAssertFalse(model.canSave, "blanks are no grade")
        model.setGrade("9.5")
        XCTAssertTrue(model.canSave)
    }

    func testTheGradeIsCutAtEightCharacters() {
        let model = make()
        model.setGraded(true)
        model.setGrade("1234567890")
        XCTAssertEqual(model.draft.grade, "12345678")
    }

    func testARawCopyNeedsNoGrade() {
        XCTAssertTrue(make().gradeValid)
    }

    // MARK: Price

    func testThePriceStartsAsThePlainAmountInTheLocale() {
        XCTAssertEqual(make(locale: us).priceText, "12.50")
        XCTAssertEqual(make(locale: de).priceText, "12,50")
        XCTAssertEqual(make(SheetFixtures.newCopy()).priceText, "")
    }

    func testAnEmptyPriceIsValidButGarbageIsNot() {
        let model = make(SheetFixtures.newCopy())
        XCTAssertTrue(model.priceValid)
        model.setPriceText("12,50")
        XCTAssertTrue(model.priceValid)
        model.setPriceText("12.5")
        XCTAssertTrue(model.priceValid)
        model.setPriceText("abc")
        XCTAssertFalse(model.priceValid)
        XCTAssertFalse(model.canSave)
        model.setPriceText("-3")
        XCTAssertFalse(model.priceValid)
        model.setPriceText("   ")
        XCTAssertTrue(model.priceValid)
    }

    func testThePriceIsCutAtTwelveCharacters() {
        let model = make(SheetFixtures.newCopy())
        model.setPriceText("1234567890123456")
        XCTAssertEqual(model.priceText, "123456789012")
    }

    func testSaveStoresCentsAndKeepsTheCopysCurrency() {
        let model = make()
        model.setPriceText("24,50")
        let saved = model.savedCopy()
        XCTAssertEqual(saved.purchasePriceCents, 2450)
        XCTAssertEqual(saved.purchaseCurrency, "USD")
    }

    func testANewPriceGetsTheLocalCurrency() {
        let model = make(SheetFixtures.newCopy())
        XCTAssertEqual(model.currency, "EUR")
        model.setPriceText("3")
        let saved = model.savedCopy()
        XCTAssertEqual(saved.purchasePriceCents, 300)
        XCTAssertEqual(saved.purchaseCurrency, "EUR")
    }

    func testNoPriceMeansNoCurrency() {
        let model = make()
        model.setPriceText("")
        let saved = model.savedCopy()
        XCTAssertNil(saved.purchasePriceCents)
        XCTAssertNil(saved.purchaseCurrency)
    }

    // MARK: Changed

    func testANewCopyIsNeverMarkedChanged() {
        let model = make(SheetFixtures.newCopy())
        model.incrementQuantity()
        XCTAssertFalse(model.changed)
    }

    func testAnUntouchedSavedCopyIsNotChanged() {
        XCTAssertFalse(make().changed)
    }

    func testEachKindOfEditMarksASavedCopyChangedAndUndoingItClearsTheMark() {
        let model = make(collections: [2])
        model.incrementQuantity()
        XCTAssertTrue(model.changed)
        model.decrementQuantity()
        XCTAssertFalse(model.changed)

        model.setPriceText("13")
        XCTAssertTrue(model.changed)
        model.setPriceText("12.50")
        XCTAssertFalse(model.changed)

        model.toggleCollection(3)
        XCTAssertTrue(model.changed)
        model.toggleCollection(3)
        XCTAssertFalse(model.changed)

        model.setFinish(.reverseHolo)
        XCTAssertTrue(model.changed)
        model.setFinish(.holo)
        XCTAssertFalse(model.changed)
    }

    // MARK: Collections

    func testAllCardsOnlyClearsTheChoice() {
        let model = make(collections: [2, 3])
        XCTAssertEqual(model.chosenCollections, [2, 3])
        model.clearCollections()
        XCTAssertTrue(model.chosenCollections.isEmpty)
        model.toggleCollection(4)
        XCTAssertEqual(model.chosenCollections, [4])
    }

    // MARK: Finish and edition

    /// The finishes the card was printed in come first; the rest stay selectable (#145).
    func testFinishChipsFollowThePrintings() {
        let model = make(SheetFixtures.newCopy())
        XCTAssertEqual(model.finishes(prints: SheetFixtures.prints), [.normal, .holo, .reverseHolo, .other])
        let holoOnly = CopySheetModel(copy: newCopyOf(SheetFixtures.holoOnly), localCurrency: "EUR")
        XCTAssertEqual(holoOnly.finishes(prints: [SheetFixtures.holoOnly]), [.holo, .normal, .reverseHolo, .other])
    }

    func testUnknownPrintingsKeepTheFixedOrder() {
        let model = make(SheetFixtures.newCopy())
        let unknown = CardEntity(id: "a", setId: "s", localId: "1", name: "A", language: "en")
        XCTAssertEqual(model.finishes(prints: [unknown]), Finish.allCases)
    }

    /// Printings are the same in every language, so a print without them borrows another print's.
    func testThePrintWithoutPrintingsBorrowsAnotherPrintsOnes() {
        var copy = SheetFixtures.newCopy()
        copy.cardLanguage = "fr"
        let model = CopySheetModel(copy: copy, localCurrency: "EUR")
        XCTAssertEqual(model.finishes(prints: SheetFixtures.prints), [.normal, .holo, .reverseHolo, .other])
    }

    func testANewCopyStartsWithTheOnlyFinishOfTheCard() {
        XCTAssertEqual(newCopyOf(SheetFixtures.holoOnly).finish, .holo)
        XCTAssertEqual(newCopyOf(SheetFixtures.venusaurEn).finish, .normal)
        XCTAssertEqual(newCopyOf(SheetFixtures.venusaurEn).cardLanguage, "en")
        XCTAssertEqual(newCopyOf(SheetFixtures.venusaurEn).id, 0)
    }

    func testLanguageEditionAndConditionEdits() {
        let model = make()
        model.setLanguage("de")
        model.setEdition(.shadowless)
        model.setCondition(.poor)
        model.setPurchaseDate(nil)
        XCTAssertEqual(model.draft.cardLanguage, "de")
        XCTAssertEqual(model.draft.edition, .shadowless)
        XCTAssertEqual(model.draft.condition, .poor)
        XCTAssertNil(model.draft.purchaseDate)
    }

    /// What Save hands over survives the store's own normalising (`OwnedCopyEntity.normalized`): raw or graded, never both.
    func testASavedGradedCopyNormalisesToNoCondition() {
        let model = make()
        model.setGraded(true)
        model.setGrader(.cgc)
        model.setGrade(" 9.5 ")
        let stored = model.savedCopy().normalized()
        XCTAssertEqual(stored.grader, .cgc)
        XCTAssertEqual(stored.grade, "9.5")
        XCTAssertNil(stored.condition)
    }
}
