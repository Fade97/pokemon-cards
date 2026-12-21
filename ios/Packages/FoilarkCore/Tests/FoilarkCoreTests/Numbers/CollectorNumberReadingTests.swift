// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

/// Port of the number tests in android `recognition/RecognitionLogicTest.kt`.
final class CollectorNumberReadingTests: XCTestCase {
    private struct Candidate: Equatable {
        let name: String
        let localId: String
        let official: Int
    }

    func testNumberKeyStripsLeadingZerosOfNumericIdsOnly() {
        XCTAssertEqual(recognitionNumberKey("006"), "6")
        XCTAssertEqual(recognitionNumberKey("000"), "0")
        XCTAssertEqual(recognitionNumberKey("tg01"), "TG01")
        XCTAssertEqual(recognitionNumberKey(" 025 "), "25")
    }

    func testRecognitionUsesKotlinDecimalDigitsAndKeepsSearchRulesSeparate() {
        XCTAssertEqual(recognitionNumberKey(" 00١٢ "), "١٢")
        XCTAssertEqual(recognitionNumberKey("00０１"), "０１")
        XCTAssertEqual(recognitionNumberKey("00²"), "00²")
        XCTAssertEqual(recognitionNumberKey("00𝟙"), "00𝟙") // Kotlin Char sees two UTF-16 surrogates.
        XCTAssertEqual(recognitionNumberKey("00TG01"), "00TG01")
        XCTAssertEqual(CardEntity.searchNumberKey("00TG01"), "TG01")
        XCTAssertEqual(CardEntity.searchNumberKey("000"), "")
        XCTAssertNil(parseCollectorNumber(["١٢/١٦٥"])) // Java's OCR regex still matches ASCII digits only.
    }

    func testParsesCollectorNumberWithTotal() {
        XCTAssertEqual(parseCollectorNumber(["SV2a JP", "006/165"]), NumberReading(number: "6", total: "165"))
        XCTAssertEqual(parseCollectorNumber(["025 / 165 ★"]), NumberReading(number: "25", total: "165"))
        XCTAssertNil(parseCollectorNumber(["Illus. Someone", "165"]))
    }

    func testOnlyClearSeparatorsCount_andTheFirstMatchWins() {
        XCTAssertEqual(parseCollectorNumber(["12|99"]), NumberReading(number: "12", total: "99"))
        XCTAssertEqual(parseCollectorNumber(["7\\102"]), NumberReading(number: "7", total: "102"))
        // OCR reading the slash as I or l: no reading rather than a wrong one.
        XCTAssertNil(parseCollectorNumber(["006I165", "006l165"]))
        // A one-digit total is no total; a four-digit number keeps its last three digits, as the regex finds them.
        XCTAssertNil(parseCollectorNumber(["6/1"]))
        XCTAssertEqual(parseCollectorNumber(["1234/165"]), NumberReading(number: "234", total: "165"))
        XCTAssertEqual(parseCollectorNumber(["no", "x 4/102 y 5/102"]), NumberReading(number: "4", total: "102"))
        // Promos and JP numbering without a total (`SVP 025`) aren't readings; the picture decides.
        XCTAssertNil(parseCollectorNumber(["SVP EN 025"]))
    }

    func testRerankMovesNumberAndTotalMatchesFirstAndKeepsOrderInsideTiers() {
        let a = Candidate(name: "a", localId: "12", official: 165)
        let b = Candidate(name: "b", localId: "6", official: 182)
        let c = Candidate(name: "c", localId: "6", official: 165)
        func run(_ reading: NumberReading?) -> [Candidate] {
            rerank([a, b, c], reading: reading, localId: \.localId, official: \.official)
        }
        XCTAssertEqual(run(NumberReading(number: "6", total: "165")), [c, b, a])
        XCTAssertEqual(run(NumberReading(number: "6", total: nil)), [b, c, a])
        XCTAssertEqual(run(nil), [a, b, c])
    }
}
