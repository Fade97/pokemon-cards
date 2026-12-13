// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import XCTest

@testable import Foilark

/// Port of `ui/lab/FinishBurstTest.kt`.
final class FinishBurstTests: XCTestCase {
    private let quad = Quad(Pt(10.04, 20.0), Pt(110.0, 20.0), Pt(110.0, 160.0), Pt(10.0, 160.0))

    private func take(_ recorder: inout BurstRecorder, at now: Int64) {
        let quad = quad
        recorder.add(nowMs: now) { at, index in
            BurstFrame(
                frame: BurstRecorder.frameName(index), crop: BurstRecorder.cropName(index), quad: quad, width: 1280,
                height: 960, similarity: 0.8, atMs: at
            )
        }
    }

    func testTakesOnlyTheBurstsCardSpacedOutUntilFull() {
        var recorder = BurstRecorder(cardKey: "en/sv03.5-006", labels: BurstLabels(), frames: 3, minGapMs: 200)
        XCTAssertTrue(recorder.accept(key: "en/sv03.5-006", nowMs: 1_000))
        take(&recorder, at: 1_000)
        XCTAssertFalse(recorder.accept(key: "en/sv03.5-006", nowMs: 1_150)) // same angle, too soon
        XCTAssertFalse(recorder.accept(key: "de/sv03.5-006", nowMs: 1_300)) // another card (or language) in view
        XCTAssertTrue(recorder.accept(key: "en/sv03.5-006", nowMs: 1_200))
        take(&recorder, at: 1_200)
        take(&recorder, at: 1_500)
        XCTAssertTrue(recorder.done)
        XCTAssertFalse(recorder.accept(key: "en/sv03.5-006", nowMs: 5_000))
        XCTAssertEqual(recorder.saved.map(\.atMs), [0, 200, 500])
        XCTAssertEqual(recorder.saved.map(\.frame), ["frame-00.jpg", "frame-01.jpg", "frame-02.jpg"])
    }

    func testTheFirstFrameCanBeAtTimeZero() {
        var recorder = BurstRecorder(cardKey: "k", labels: BurstLabels(), frames: 2, minGapMs: 200)
        take(&recorder, at: 0)
        XCTAssertFalse(recorder.accept(key: "k", nowMs: 100))
        XCTAssertTrue(recorder.accept(key: "k", nowMs: 200))
        take(&recorder, at: 200)
        XCTAssertEqual(recorder.saved.map(\.atMs), [0, 200])
    }

    func testBurstJsonCarriesLabelsAndFrames() throws {
        var recorder = BurstRecorder(
            cardKey: "en/sv03.5-006", labels: BurstLabels(finish: .reverse, holder: .toploader, light: .torch), frames: 1
        )
        take(&recorder, at: 0)
        let json = burstJson(
            id: "20261119-120000-en-sv03.5-006", cardId: "sv03.5-006", lang: "en", labels: recorder.labels, torch: true,
            frames: recorder.saved, createdAt: "2026-11-19T12:00:00Z", device: "SM-S938B", app: "0.1.0-debug"
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json.data()) as? [String: Any])
        XCTAssertEqual(object["format"] as? Int, 1)
        XCTAssertEqual(["finish", "holder", "light"].compactMap { object[$0] as? String }, ["reverse", "toploader", "torch"])
        XCTAssertEqual(object["torch"] as? Bool, true)
        XCTAssertEqual(object["id"] as? String, "20261119-120000-en-sv03.5-006")
        XCTAssertEqual(object["cardId"] as? String, "sv03.5-006")
        XCTAssertEqual(object["lang"] as? String, "en")
        XCTAssertEqual(object["device"] as? String, "SM-S938B")
        XCTAssertEqual(object["createdAt"] as? String, "2026-11-19T12:00:00Z")
        let frames = try XCTUnwrap(object["frames"] as? [[String: Any]])
        XCTAssertEqual(frames.count, 1)
        let frame = frames[0]
        XCTAssertEqual(frame["frame"] as? String, "frame-00.jpg")
        XCTAssertEqual(frame["crop"] as? String, "crop-00.jpg")
        // One decimal for the corners: 10.04 → 10.
        XCTAssertEqual(frame["quad"] as? [[Double]], [[10, 20], [110, 20], [110, 160], [10, 160]])
        XCTAssertEqual(try XCTUnwrap(frame["similarity"] as? Double), 0.8, accuracy: 1e-9)
        XCTAssertEqual(frame["width"] as? Int, 1280)
        XCTAssertEqual(frame["height"] as? Int, 960)
        XCTAssertEqual(frame["atMs"] as? Int, 0)
    }

    func testLabelKeysAreTheOnesMlFinishSetReads() {
        XCTAssertEqual(BurstFinish.allCases.map(\.key), ["normal", "holo", "reverse"])
        XCTAssertEqual(BurstHolder.allCases.map(\.key), ["bare", "penny", "double", "toploader", "binder"])
        XCTAssertEqual(BurstLight.allCases.map(\.key), ["room", "daylight", "torch"])
        XCTAssertEqual(BurstLabels(), BurstLabels(finish: .normal, holder: .bare, light: .room))
    }
}
