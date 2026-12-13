// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

final class LiveScanDeciderTests: XCTestCase {
    private let decider = LiveScanDecider<String>()
    private var now: Int64 = 0

    private func sure(_ key: String, related: Set<String> = []) -> FrameSignal<String> {
        .identified(key: key, related: related, similarity: 0.7, unsure: nil, payload: "\(key)@0.7")
    }

    private func unsure(
        _ key: String, related: Set<String> = [], similarity: Float = 0.6, reason: ScanReviewReason = .numberNotRead
    ) -> FrameSignal<String> {
        .identified(key: key, related: related, similarity: similarity, unsure: reason, payload: "\(key)@\(similarity)")
    }

    @discardableResult
    private func frame(_ signal: FrameSignal<String>) -> ScanEvent<String>? {
        now += 100
        return decider.onFrame(now: now, signal: signal)
    }

    @discardableResult
    private func frames(_ count: Int, _ signal: FrameSignal<String>) -> [ScanEvent<String>] {
        (0..<count).compactMap { _ in frame(signal) }
    }

    func testTwoAgreeingFramesEndingConfidentAddOnce() {
        XCTAssertNil(frame(unsure("a")))
        XCTAssertEqual(frame(sure("a")), .add("a@0.7"))
        XCTAssertEqual(frames(50, sure("a")), [])
        XCTAssertTrue(decider.isHandled(key: "a"))
    }

    func testForgottenCardIsDecidedAgainWhileStillInView() {
        frame(unsure("a"))
        XCTAssertEqual(frame(sure("a")), .add("a@0.7"))
        decider.forget(key: "b")
        XCTAssertTrue(decider.isHandled(key: "a"))
        decider.forget(key: "a")
        XCTAssertFalse(decider.isHandled(key: "a"))
        XCTAssertNil(frame(sure("a")))
        XCTAssertEqual(frame(sure("a")), .add("a@0.7"))
    }

    func testOnlyOneConfidentFrameDoesNotAdd() {
        XCTAssertNil(frame(sure("a")))
        XCTAssertNil(frame(sure("b")))
    }

    func testStayingUnsureReviewsOnceWithMostSimilarFrame() {
        XCTAssertEqual(frames(10, unsure("a", similarity: 0.5)), [])
        XCTAssertNil(frame(unsure("a", similarity: 0.9, reason: .similarCards)))
        XCTAssertEqual(frames(15, unsure("a", similarity: 0.5)), [.review("a@0.9", reason: .similarCards)])
        XCTAssertEqual(frames(30, unsure("a")), [])
    }

    func testReviewPicksMostFrequentCard() {
        frames(4, unsure("a", related: ["b"]))
        frames(2, unsure("b", related: ["a"]))
        XCTAssertEqual(frames(20, .unreadable), [.review("a@0.6", reason: .numberNotRead)])
    }

    func testTakenAwayUnsureCardReviewsButGlimpseDoesNot() {
        frames(3, unsure("a"))
        XCTAssertEqual(frames(9, .empty), [.review("a@0.6", reason: .numberNotRead)])
        now += 10_000
        frames(2, unsure("b"))
        XCTAssertEqual(frames(20, .empty), [])
    }

    func testRelatedCandidateFlickerIsSameCard() {
        frame(unsure("a", related: ["a-en"]))
        frame(sure("a", related: ["a-en"]))
        XCTAssertEqual(frames(30, unsure("a-en", related: ["a"])), [])
    }

    func testRelatedCandidateWithConsistentNumberBecomesNextCard() {
        frames(2, sure("a", related: ["b", "c"]))
        XCTAssertFalse(decider.isHandled(key: "b"))
        XCTAssertEqual(frames(10, unsure("b", related: ["a"])), [])
        XCTAssertEqual(frames(10, sure("b", related: ["a"])), [.add("b@0.7")])
        XCTAssertTrue(decider.isHandled(key: "b"))
        XCTAssertEqual(frames(30, sure("b", related: ["a"])), [])
    }

    func testNextCardAfterEmptyGuideAddsAtOnce() {
        frames(2, sure("a"))
        frames(9, .empty)
        XCTAssertNil(frame(sure("b")))
        XCTAssertEqual(frame(sure("b")), .add("b@0.7"))
    }

    func testUnrelatedCardWithoutGapRequiresRunOfFrames() {
        frames(2, sure("a"))
        XCTAssertNil(frame(sure("x")))
        frames(3, sure("a"))
        XCTAssertTrue(decider.isHandled(key: "a"))
        XCTAssertEqual(frames(4, sure("b")), [.add("b@0.7")])
    }

    func testSameCardBackWithinCooldownDoesNotAddAgain() {
        frames(2, sure("a"))
        frames(9, .empty)
        XCTAssertFalse(decider.isHandled(key: "a"))
        XCTAssertEqual(frames(5, sure("a")), [])
    }

    func testSecondCopyOfSameCardAddsAfterCooldown() {
        frames(2, sure("a"))
        frames(30, .empty)
        XCTAssertEqual(frames(2, sure("a")), [.add("a@0.7")])
    }

    func testUnreadableFramesKeepCardPresent() {
        frames(2, sure("a"))
        frames(20, .unreadable)
        frames(5, .empty)
        XCTAssertTrue(decider.isHandled(key: "a"))
        decider.reset()
        XCTAssertFalse(decider.isHandled(key: "a"))
    }
}
