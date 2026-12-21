// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// `CopyLabels` (android `ui/collections/CopyLabels.kt`): the words for a copy's print and state, which the card
/// detail's copy rows, the collection lists and the sheet's chips all share.
final class CopyLabelsTests: XCTestCase {
    private func copy(
        finish: Finish = .normal, edition: Edition = .unlimited, condition: Condition? = .nearMint,
        grader: Grader? = nil, grade: String? = nil
    ) -> OwnedCopyEntity {
        OwnedCopyEntity(
            cardId: "x-1", cardLanguage: "en", finish: finish, edition: edition, condition: condition,
            grader: grader, grade: grade, createdAt: .epoch
        )
    }

    func testFinishLabels() {
        XCTAssertEqual(CopyLabels.finish(.normal), "Normal")
        XCTAssertEqual(CopyLabels.finish(.holo), "Holo")
        XCTAssertEqual(CopyLabels.finish(.reverseHolo), "Reverse holo")
        XCTAssertEqual(CopyLabels.finish(.other), "Other finish")
    }

    func testEditionLabels() {
        XCTAssertEqual(CopyLabels.edition(.unlimited), "Unlimited")
        XCTAssertEqual(CopyLabels.edition(.firstEdition), "1st edition")
        XCTAssertEqual(CopyLabels.edition(.shadowless), "Shadowless")
    }

    /// In full words, never "LP" (#218).
    func testConditionLabelsAreFullWords() {
        XCTAssertEqual(CopyLabels.condition(.nearMint), "Near mint")
        XCTAssertEqual(CopyLabels.condition(.lightlyPlayed), "Lightly played")
        XCTAssertEqual(CopyLabels.condition(.moderatelyPlayed), "Moderately played")
        XCTAssertEqual(CopyLabels.condition(.heavilyPlayed), "Heavily played")
        XCTAssertEqual(CopyLabels.condition(.poor), "Poor")
    }

    func testEveryCaseHasALabel() {
        for finish in Finish.allCases { XCTAssertFalse(CopyLabels.finish(finish).hasPrefix("finish_"), "\(finish)") }
        for edition in Edition.allCases { XCTAssertFalse(CopyLabels.edition(edition).hasPrefix("edition_"), "\(edition)") }
        for condition in Condition.allCases { XCTAssertFalse(CopyLabels.condition(condition).hasPrefix("review_"), "\(condition)") }
        for grader in Grader.allCases { XCTAssertFalse(CopyLabels.graderName(grader).hasPrefix("grader_"), "\(grader)") }
    }

    func testGraderNames() {
        XCTAssertEqual(CopyLabels.graderName(.psa), "PSA")
        XCTAssertEqual(CopyLabels.graderName(.cgc), "CGC")
        XCTAssertEqual(CopyLabels.graderName(.bgs), "BGS")
        XCTAssertEqual(CopyLabels.graderName(.other), "Other")
    }

    /// "1st edition Holo, PSA 9" and "Reverse holo, Near mint": the print and state in one line.
    func testCopyDescription() {
        XCTAssertEqual(CopyLabels.copyDescription(copy(finish: .reverseHolo)), "Reverse holo, Near mint")
        XCTAssertEqual(
            CopyLabels.copyDescription(copy(finish: .holo, edition: .firstEdition, condition: nil, grader: .psa, grade: "9")),
            "1st edition Holo, PSA 9"
        )
        XCTAssertEqual(CopyLabels.copyDescription(copy(finish: .normal, edition: .shadowless)), "Shadowless Normal, Near mint")
    }

    func testCopyDescriptionOfAGradedCopyWithoutGradeNamesTheGrader() {
        XCTAssertEqual(CopyLabels.copyDescription(copy(condition: nil, grader: .bgs)), "Normal, BGS")
        XCTAssertEqual(CopyLabels.copyDescription(copy(condition: nil, grader: .other, grade: "A")), "Normal, Other A")
    }

    func testCopyDescriptionWithNeitherConditionNorGraderStopsAtTheFinish() {
        XCTAssertEqual(CopyLabels.copyDescription(copy(finish: .holo, condition: nil)), "Holo")
    }

    func testLanguageNameInTheUiLanguage() {
        XCTAssertEqual(CopyLabels.languageName("de", locale: Locale(identifier: "en")), "German")
        XCTAssertEqual(CopyLabels.languageName("en", locale: Locale(identifier: "en")), "English")
        XCTAssertEqual(CopyLabels.languageName("de", locale: Locale(identifier: "de")), "Deutsch")
    }

    func testLanguageList() {
        let en = Locale(identifier: "en")
        XCTAssertEqual(CopyLabels.languageList([], and: "and", locale: en), "")
        XCTAssertEqual(CopyLabels.languageList(["en"], and: "and", locale: en), "English")
        XCTAssertEqual(CopyLabels.languageList(["en", "de"], and: "and", locale: en), "English and German")
        XCTAssertEqual(CopyLabels.languageList(["en", "de", "fr"], and: "and", locale: en), "English, German and French")
    }

    func testFormatDateIsTheMediumStyleOfTheLocale() throws {
        let date = try XCTUnwrap(LocalDate(year: 2026, month: 3, day: 12))
        XCTAssertEqual(CopyLabels.formatDate(date, locale: Locale(identifier: "en_US")), "Mar 12, 2026")
        XCTAssertEqual(CopyLabels.formatDate(date, locale: Locale(identifier: "de_DE")), "12.03.2026")
    }

    /// A day has no zone: it reads the same on a phone far from UTC.
    func testFormatDateDoesNotShiftWithTheZone() throws {
        let date = try XCTUnwrap(LocalDate(year: 2026, month: 1, day: 1))
        XCTAssertEqual(CopyLabels.formatDate(date, locale: Locale(identifier: "en_US")), "Jan 1, 2026")
    }
}
