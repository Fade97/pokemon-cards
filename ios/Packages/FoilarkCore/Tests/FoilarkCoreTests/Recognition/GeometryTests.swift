// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import FoilarkCore

final class GeometryTests: XCTestCase {
    private let tilted = Quad(Pt(612.5, 301.25), Pt(1180, 340.75), Pt(1141.5, 1150), Pt(571, 1108.5))

    func testOrderedQuadIsTopLeftClockwiseAndPortrait() {
        let portrait = Quad(Pt(10, 100), Pt(80, 0), Pt(10, 0), Pt(80, 100)).ordered()
        XCTAssertEqual(portrait, Quad(Pt(10, 0), Pt(80, 0), Pt(80, 100), Pt(10, 100)))
        let landscape = Quad.rectangle(x: 0, y: 0, width: 100, height: 70).ordered()
        XCTAssertEqual(landscape[0], Pt(100, 0))
        XCTAssertEqual(portrait.roll(-1), portrait.roll(3))
        XCTAssertEqual(portrait.scaled(2).maxAbsDiff(portrait), 100)
    }

    private func detection(dx: Double = 0, score: Double = 0.5) -> Detection {
        Detection(quad: .rectangle(x: 100 + dx, y: 100, width: 630, height: 880), score: score)
    }

    func testMissingAndLowScoreOutlines() {
        XCTAssertEqual(outlineGate(current: nil, previous: detection()), .noOutline)
        XCTAssertEqual(outlineGate(current: detection(score: 0.2), previous: detection()), .lowScore(0.2))
    }

    func testTwistedWideAndShearedOutlinesAreRejected() {
        let twisted = Quad(Pt(100, 100), Pt(730, 980), Pt(730, 100), Pt(100, 980))
        let wide = Quad.rectangle(x: 100, y: 100, width: 1260, height: 880)
        let sheared = Quad(Pt(100, 100), Pt(730, 100), Pt(1430, 980), Pt(800, 980))
        for quad in [twisted, wide, sheared] {
            XCTAssertEqual(outlineGate(current: Detection(quad: quad, score: 0.5), previous: detection()), .badShape)
        }
    }

    func testCardShapeAllowsPerspective() {
        XCTAssertTrue(Quad(Pt(180, 100), Pt(650, 100), Pt(730, 980), Pt(100, 980)).looksLikeCard())
        XCTAssertTrue(detection().quad.looksLikeCard())
    }

    func testGateNeedsSimilarOutlineInTwoFrames() {
        XCTAssertEqual(outlineGate(current: detection(), previous: nil), .moving)
        XCTAssertEqual(outlineGate(current: detection(dx: 10), previous: detection()), .accepted)
        XCTAssertEqual(outlineGate(current: detection(dx: 80), previous: detection()), .moving)
    }

    func testGuideIsCenteredAndSearchAreaStaysInFrame() {
        let guide = ScanGuide.forFrame(width: 1080, height: 1440)
        let (width, height) = guide.box.widthHeight()
        XCTAssertEqual(width / height, cardAspect, accuracy: 1e-9)
        XCTAssertEqual(height, 0.78 * 1440, accuracy: 1e-9)
        XCTAssertEqual(guide.box.mean().x, 540, accuracy: 1e-9)
        let area = guide.searchArea
        XCTAssertGreaterThanOrEqual(area.x, 0)
        XCTAssertGreaterThanOrEqual(area.y, 0)
        XCTAssertLessThanOrEqual(area.x + area.width, 1080)
        XCTAssertLessThanOrEqual(area.y + area.height, 1440)
        XCTAssertGreaterThan(Double(area.width), width)
        XCTAssertLessThan(area.height, 1440)
    }

    func testGuideAndFallbackAreCappedByFrameWidth() {
        XCTAssertEqual(ScanGuide.forFrame(width: 600, height: 1440).box.widthHeight().width, 540, accuracy: 1e-9)
        let fallback = ScanGuide.centerCropFallback(width: 600, height: 1440)
        let (width, height) = fallback.widthHeight()
        XCTAssertEqual(width, 570, accuracy: 1e-9)
        XCTAssertEqual(width / height, cardAspect, accuracy: 1e-9)
        XCTAssertEqual(fallback.mean(), Pt(300, 720))
    }

    func testStabilityRequiresThreeAgreeingFramesAndToleratesGaps() {
        var stability = MatchStability()
        XCTAssertFalse(stability.add(timeMs: 0, key: "a"))
        XCTAssertFalse(stability.add(timeMs: 100, key: "a"))
        XCTAssertFalse(stability.isStable(timeMs: 300))
        XCTAssertTrue(stability.add(timeMs: 500, key: "a"))
        XCTAssertFalse(stability.add(timeMs: 600, key: "b"))
        XCTAssertFalse(stability.isStable(timeMs: 5000))
        stability.clear()
        XCTAssertFalse(stability.isStable(timeMs: 5000))
    }

    func testTwoPassGuideMatchesPython() {
        XCTAssertEqual(TwoPass.guideBox(quad: tilted, width: 1536, height: 2048),
                       PixelRect(x: 478, y: 170, width: 795, height: 1110))
    }

    func testTwoPassGuideIsClippedToImage() {
        let corner = Quad.rectangle(x: 20, y: 1500, width: 380, height: 530)
        XCTAssertEqual(TwoPass.guideBox(quad: corner, width: 1536, height: 2048),
                       PixelRect(x: 0, y: 1401, width: 470, height: 647))
    }

    func testTwoPassUprightGuideArithmetic() {
        let width = 700 * cardAspect
        let quad = Quad.rectangle(x: 1000 - width / 2, y: 650, width: width, height: 700)
        XCTAssertEqual(TwoPass.guideBox(quad: quad, width: 4000, height: 4000),
                       PixelRect(x: 656, y: 519, width: 687, height: 961))
    }

    func testTwoPassGuideDoesNotDependOnCornerOrder() throws {
        let expected = TwoPass.guideBox(quad: tilted, width: 1536, height: 2048)
        for k in 1...3 {
            XCTAssertEqual(TwoPass.guideBox(quad: tilted.roll(k), width: 1536, height: 2048), expected)
        }
        let reversed = try XCTUnwrap(Quad(points: tilted.points.reversed()))
        XCTAssertEqual(TwoPass.guideBox(quad: reversed, width: 1536, height: 2048), expected)
    }

    func testTwoPassSkipsRefinementUnder24Pixels() {
        for size in [(10.0, 14.0), (16, 22)] {
            let rect = Quad.rectangle(x: 100, y: 100, width: size.0, height: size.1)
            XCTAssertNil(TwoPass.refineBox(quad: rect, width: 640, height: 480))
        }
        let offLeft = Quad.rectangle(x: -245, y: 100, width: 220, height: 300)
        XCTAssertEqual(TwoPass.guideBox(quad: offLeft, width: 640, height: 480).width, 12)
        XCTAssertNil(TwoPass.refineBox(quad: offLeft, width: 640, height: 480))
        XCTAssertEqual(TwoPass.refineBox(quad: tilted, width: 1536, height: 2048),
                       TwoPass.guideBox(quad: tilted, width: 1536, height: 2048))
    }

    func testSecondPassWinsOnlyWithStrictlyHigherSimilarity() {
        let first = (Float(0.5), "first")
        for value in [Float(0.7), 0.5, 0.3, .nan] {
            let result = TwoPass.keepHigherSim(first: first, second: (value, "second"))
            XCTAssertEqual(result.usedSecond, value == 0.7)
            XCTAssertEqual(result.value, value == 0.7 ? "second" : "first")
        }
        XCTAssertFalse(TwoPass.keepHigherSim(first: first, second: nil).usedSecond)
    }

    func testLineIntersectionsRecoverCornersAndRejectParallelEdges() {
        let lines = [(Pt(0, 0), Pt(1, 0)), (Pt(10, 0), Pt(0, 1)), (Pt(10, 20), Pt(-1, 0)), (Pt(0, 20), Pt(0, -1))]
        XCTAssertEqual(intersectAll(lines), Quad.rectangle(x: 0, y: 0, width: 10, height: 20))
        XCTAssertNil(intersectAll([lines[0], lines[2], lines[1], lines[3]]))
    }
}
