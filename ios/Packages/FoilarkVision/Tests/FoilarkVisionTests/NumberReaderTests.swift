// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import Foundation
import os
import XCTest

@testable import FoilarkVision

/// Ports of Android's `RecognitionLogicTest` (collector-number part) and `TimedNumberReaderTest`.
final class CollectorNumberReadingTests: XCTestCase {
    func testNumberKeyStripsLeadingZerosOfNumericIdsOnly() {
        XCTAssertEqual(recognitionNumberKey("006"), "6")
        XCTAssertEqual(recognitionNumberKey("000"), "0")
        XCTAssertEqual(recognitionNumberKey("tg01"), "TG01")
        XCTAssertEqual(recognitionNumberKey(" 25 "), "25")
    }

    func testParsesCollectorNumberWithTotal() {
        XCTAssertEqual(parseCollectorNumber(["SV2a JP", "006/165"]), NumberReading(number: "6", total: "165"))
        XCTAssertEqual(parseCollectorNumber(["025 / 165 ★"]), NumberReading(number: "25", total: "165"))
        XCTAssertNil(parseCollectorNumber(["Illus. Someone", "165"]))
    }

    func testRegexSemanticsMatchKotlin() {
        // Leftmost match, greedy digits with backtracking, only /, | and \ as separators.
        XCTAssertEqual(parseCollectorNumber(["1234/56"]), NumberReading(number: "234", total: "56"))
        XCTAssertEqual(parseCollectorNumber(["12|345"]), NumberReading(number: "12", total: "345"))
        XCTAssertEqual(parseCollectorNumber(["7\\08"]), NumberReading(number: "7", total: "08"))
        XCTAssertEqual(parseCollectorNumber(["056/1659"]), NumberReading(number: "56", total: "165"))
        XCTAssertNil(parseCollectorNumber(["056I165", "5/1", "/165"]))
        XCTAssertEqual(parseCollectorNumber(["no", "x 9 /\t12 y"]), NumberReading(number: "9", total: "12"))
    }

    func testRerankWithParsedReading() throws {
        func card(_ localId: String, _ official: Int) -> RefCard {
            RefCard(key: "en/\(localId)-\(official)", cardId: "\(localId)-\(official)", lang: "en", setId: "s",
                    setName: "S", localId: localId, official: official, name: "n", imageUrl: "u")
        }
        let candidates = [card("7", 100), card("006", 99), card("6", 165), card("8", 165)].enumerated().map {
            Match(index: $0.offset, card: $0.element, similarity: 0.9 - Float($0.offset) * 0.01)
        }
        let reading = try XCTUnwrap(parseCollectorNumber(["006/165"]))
        let ranked = rerank(candidates: candidates, reading: reading).map(\.card.cardId)
        XCTAssertEqual(ranked, ["6-165", "006-99", "7-100", "8-165"])
    }
}

final class TimedNumberReaderTests: XCTestCase {
    /// Answers with `answer` right away, or keeps the callback for the test when `answer` is nil.
    private final class FakeReader: NumberReader, @unchecked Sendable {
        private let lock = NSLock()
        private var _answer: Result<[String], any Error>?
        private var _pending: [@Sendable (Result<[String], any Error>) -> Void] = []
        private var _reads = 0

        init(answer: Result<[String], any Error>? = nil) { _answer = answer }

        var answer: Result<[String], any Error>? {
            get { lock.withLock { _answer } }
            set { lock.withLock { _answer = newValue } }
        }

        var pending: [@Sendable (Result<[String], any Error>) -> Void] { lock.withLock { _pending } }
        var reads: Int { lock.withLock { _reads } }

        func read(_ strip: BGRAImage, onDone: @escaping @Sendable (Result<[String], any Error>) -> Void) throws {
            let answer: Result<[String], any Error>? = lock.withLock {
                _reads += 1
                if _answer == nil { _pending.append(onDone) }
                return _answer
            }
            if let answer { onDone(answer) }
        }
    }

    private struct BadImage: Error {}
    private struct Closed: Error {}

    private let strip = BGRAImage(data: Data(count: 8 * 4 * 4), width: 8, height: 4)!

    func testReturnsTheReadersLines() throws {
        let reader = FakeReader(answer: .success(["Pikachu", "025/165"]))
        XCTAssertEqual(try TimedNumberReader(reader: reader, timeoutMs: 1_000).read(strip), ["Pikachu", "025/165"])
    }

    func testRethrowsTheReadersError() {
        let reader = FakeReader(answer: .failure(BadImage()))
        let ocr = TimedNumberReader(reader: reader, timeoutMs: 1_000)
        XCTAssertThrowsError(try ocr.read(strip)) { XCTAssertTrue($0 is BadImage) }
        XCTAssertFalse(ocr.busy)
    }

    func testWaitsForAnAnswerFromAnotherThread() throws {
        struct Late: NumberReader {
            func read(_ strip: BGRAImage, onDone: @escaping @Sendable (Result<[String], any Error>) -> Void) throws {
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) { onDone(.success(["TG05/TG30"])) }
            }
        }
        XCTAssertEqual(try TimedNumberReader(reader: Late(), timeoutMs: 5_000).read(strip), ["TG05/TG30"])
    }

    func testATimedOutReadSkipsTheNextOnesUntilItIsDone() throws {
        let reader = FakeReader()
        let ocr = TimedNumberReader(reader: reader, timeoutMs: 50)

        XCTAssertThrowsError(try ocr.read(strip)) { XCTAssertTrue($0 is NumberReaderTimeoutError) }
        XCTAssertTrue(ocr.busy)
        // The stuck read still runs: new ones fail at once and never reach the reader, so nothing queues behind it.
        let started = DispatchTime.now()
        for _ in 0..<3 {
            XCTAssertThrowsError(try ocr.read(strip)) { XCTAssertTrue($0 is NumberReaderBusyError) }
        }
        XCTAssertLessThan(RecognitionEngine.ms(since: started), 50, "busy reads must not wait for the timeout")
        XCTAssertEqual(reader.reads, 1)

        // Once it is done (its late answer is dropped), reads work again.
        XCTAssertEqual(reader.pending.count, 1)
        reader.pending[0](.success(["old"]))
        XCTAssertFalse(ocr.busy)
        reader.answer = .success(["001/165"])
        XCTAssertEqual(try ocr.read(strip), ["001/165"])
        XCTAssertEqual(reader.reads, 2)
    }

    func testAReaderThatAnswersTwiceDoesNotFreeALaterReadsSlot() {
        let reader = FakeReader()
        let ocr = TimedNumberReader(reader: reader, timeoutMs: 50)
        XCTAssertThrowsError(try ocr.read(strip))
        let first = reader.pending[0]
        first(.success([]))
        XCTAssertThrowsError(try ocr.read(strip))
        // The first read's callback again: the second read is still running.
        first(.success([]))
        XCTAssertTrue(ocr.busy)
    }

    func testAReaderThatThrowsFreesTheSlot() throws {
        final class Failing: NumberReader, @unchecked Sendable {
            private let fail = OSAllocatedUnfairLock(initialState: true)
            func stopFailing() { fail.withLock { $0 = false } }
            func read(_ strip: BGRAImage, onDone: @escaping @Sendable (Result<[String], any Error>) -> Void) throws {
                if fail.withLock({ $0 }) { throw Closed() }
                onDone(.success(["ok"]))
            }
        }
        let reader = Failing()
        let ocr = TimedNumberReader(reader: reader, timeoutMs: 1_000)
        XCTAssertThrowsError(try ocr.read(strip)) { XCTAssertTrue($0 is Closed) }
        XCTAssertFalse(ocr.busy)
        reader.stopFailing()
        XCTAssertEqual(try ocr.read(strip), ["ok"])
    }
}
