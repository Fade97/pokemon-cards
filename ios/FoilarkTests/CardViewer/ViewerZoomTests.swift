// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import XCTest

@testable import Foilark

/// The card viewer's zoom, pan, paging and swipe-to-close geometry (#166). Ported from Android `ViewerZoomTest`.
final class ViewerZoomTests: XCTestCase {
    private let phone = CGSize(width: 1080, height: 2340)

    /// A card fitted to the width of the phone.
    private var card: CGSize { CGSize(width: 1080, height: 1080 / cardAspect) }

    private func assertPoint(_ expected: CGPoint, _ actual: CGPoint, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(expected.x, actual.x, accuracy: 0.001, "x", file: file, line: line)
        XCTAssertEqual(expected.y, actual.y, accuracy: 0.001, "y", file: file, line: line)
    }

    func testACardFitsTheWidthOfAPortraitPhoneAndTheHeightOfALandscapeOne() {
        let portrait = ViewerZoom.fit(CGSize(width: 600, height: 825), in: phone)
        XCTAssertEqual(portrait.width, 1080, accuracy: 0.01)
        XCTAssertEqual(portrait.height, 1485, accuracy: 0.01)

        let landscape = ViewerZoom.fit(CGSize(width: 600, height: 825), in: CGSize(width: 2340, height: 1080))
        XCTAssertEqual(landscape.height, 1080, accuracy: 0.01)
        XCTAssertEqual(landscape.width, 785.45, accuracy: 0.01)
    }

    func testAnImageWithoutAKnownSizeFillsTheContainer() {
        XCTAssertEqual(ViewerZoom.fit(nil, in: phone), phone)
        XCTAssertEqual(ViewerZoom.fit(CGSize(width: 0, height: 0), in: phone), phone)
        XCTAssertEqual(ViewerZoom.fit(CGSize(width: CGFloat.nan, height: 10), in: phone), phone)
        XCTAssertEqual(ViewerZoom.fit(CGSize(width: CGFloat.infinity, height: 10), in: phone), phone)
    }

    func testScaleStaysBetweenTheFittedImageAndFiveTimesIt() {
        XCTAssertEqual(ViewerZoom.clampScale(0.4), 1)
        XCTAssertEqual(ViewerZoom.clampScale(3), 3)
        XCTAssertEqual(ViewerZoom.clampScale(12), 5)
    }

    func testADoubleTapZoomsInFromTheFittedImageAndBackOutFromAnyZoom() {
        XCTAssertEqual(ViewerZoom.doubleTapTarget(1), ViewerZoom.doubleTapScale)
        XCTAssertEqual(ViewerZoom.doubleTapTarget(1.6), 1)
        XCTAssertEqual(ViewerZoom.doubleTapTarget(5), 1)
        // Rounding after a pinch back to the fitted size does not count as zoomed.
        XCTAssertEqual(ViewerZoom.doubleTapTarget(1.004), ViewerZoom.doubleTapScale)
        XCTAssertEqual(ViewerZoom.doubleTapScale, 2.5)
    }

    func testTheFittedImageCannotBePanned() {
        assertPoint(.zero, ViewerZoom.clampOffset(CGPoint(x: 300, y: -200), scale: 1, content: card, container: phone))
    }

    func testAZoomedImagePansOnlyAsFarAsItOverhangsTheScreen() {
        // At 2× the card is 2160 × 3017 px: 540 px over each side, 338 px over the top and bottom.
        let clamped = ViewerZoom.clampOffset(CGPoint(x: 5000, y: -5000), scale: 2, content: card, container: phone)
        XCTAssertEqual(clamped.x, 540, accuracy: 0.01)
        XCTAssertEqual(clamped.y, -(card.height * 2 - phone.height) / 2, accuracy: 0.01)

        let inside = ViewerZoom.clampOffset(CGPoint(x: 100, y: 50), scale: 2, content: card, container: phone)
        assertPoint(CGPoint(x: 100, y: 50), inside)
    }

    func testAnAxisTheZoomedImageDoesNotFillStaysCentred() {
        // At 1.2× the card is 1296 px wide (overhangs) but 1810 px high (shorter than the screen).
        let clamped = ViewerZoom.clampOffset(CGPoint(x: 500, y: 400), scale: 1.2, content: card, container: phone)
        XCTAssertEqual(clamped.x, 108, accuracy: 0.01)
        XCTAssertEqual(clamped.y, 0, accuracy: 0.01)
    }

    func testZoomingKeepsThePointUnderTheFingersInPlace() {
        let focus = CGPoint(x: 200, y: -300)
        let offset = ViewerZoom.zoomAround(.zero, scale: 1, newScale: 2, focus: focus)
        // The content point under the focus before: (focus - offset) / scale. After: the same point maps to focus.
        assertPoint(focus, CGPoint(x: focus.x * 2 + offset.x, y: focus.y * 2 + offset.y))

        assertPoint(.zero, ViewerZoom.zoomAround(.zero, scale: 1, newScale: 3, focus: .zero))
        // Halving the zoom around the centre halves the pan.
        assertPoint(CGPoint(x: 200, y: 0), ViewerZoom.zoomAround(CGPoint(x: 400, y: 0), scale: 2, newScale: 1, focus: .zero))
    }

    func testADoubleTapZoomEndsWithinTheBounds() {
        // A double tap near the top left corner of the fitted card: the zoomed card may not leave a gap at that edge.
        let focus = CGPoint(x: -540, y: -742)
        let target = ViewerZoom.doubleTapTarget(1)
        let end = ViewerZoom.clampOffset(
            ViewerZoom.zoomAround(.zero, scale: 1, newScale: target, focus: focus),
            scale: target,
            content: card,
            container: phone
        )
        XCTAssertEqual(end.x, (card.width * target - phone.width) / 2, accuracy: 0.01)
        XCTAssertEqual(end.y, (card.height * target - phone.height) / 2, accuracy: 0.01)
    }

    func testALongOrFastSwipeDownClosesAShortSlowOneDoesNot() {
        let fling: CGFloat = 3000
        XCTAssertTrue(ViewerZoom.shouldDismiss(dragY: 400, velocityY: 0, height: 2340, flingVelocity: fling))
        XCTAssertTrue(ViewerZoom.shouldDismiss(dragY: 60, velocityY: 4000, height: 2340, flingVelocity: fling))
        XCTAssertFalse(ViewerZoom.shouldDismiss(dragY: 200, velocityY: 500, height: 2340, flingVelocity: fling))
    }

    func testAnUpwardFlingOrNoDragNeverCloses() {
        XCTAssertFalse(ViewerZoom.shouldDismiss(dragY: 0, velocityY: 9000, height: 2340, flingVelocity: 3000))
        XCTAssertFalse(ViewerZoom.shouldDismiss(dragY: 120, velocityY: -9000, height: 2340, flingVelocity: 3000))
    }

    func testTheBackdropFadesWithTheDragButNeverDisappears() {
        XCTAssertEqual(ViewerZoom.backdropAlpha(dragY: 0, height: 2340), 1)
        let half = ViewerZoom.backdropAlpha(dragY: 2340 * ViewerZoom.dismissFraction, height: 2340)
        XCTAssertTrue(half < 1 && half > 0.35)
        XCTAssertEqual(ViewerZoom.backdropAlpha(dragY: 5000, height: 2340), 0.35, accuracy: 0.001)
        XCTAssertEqual(ViewerZoom.backdropAlpha(dragY: 100, height: 0), 1)
    }

    func testOnlyAnAnimatorScaleOfZeroCountsAsReducedMotion() {
        XCTAssertTrue(PearlMotion.isReducedMotion(animatorDurationScale: 0))
        XCTAssertFalse(PearlMotion.isReducedMotion(animatorDurationScale: 0.5))
        XCTAssertFalse(PearlMotion.isReducedMotion(animatorDurationScale: 1))
    }

    // MARK: VoiceOver and keyboard pans (#221, #250)

    func testPanStepsAreAQuarterOfTheScreenAndShowMoreInTheirDirection() {
        let steps = ViewerZoom.panSteps(container: phone)
        // "Show more to the left" moves the image right, and so on.
        assertPoint(CGPoint(x: 270, y: 0), steps[0])
        assertPoint(CGPoint(x: -270, y: 0), steps[1])
        assertPoint(CGPoint(x: 0, y: 585), steps[2])
        assertPoint(CGPoint(x: 0, y: -585), steps[3])
    }

    func testOnlyPansThatStillMoveTheImageAreOffered() {
        // Fitted: nothing to pan.
        XCTAssertEqual(ViewerZoom.possiblePans(offset: .zero, scale: 1, content: card, container: phone), [false, false, false, false])
        // Zoomed and centred: every direction.
        XCTAssertEqual(ViewerZoom.possiblePans(offset: .zero, scale: 2, content: card, container: phone), [true, true, true, true])
        // At the left edge (image moved fully right): no more to the left.
        let leftEdge = CGPoint(x: 540, y: 0)
        XCTAssertEqual(ViewerZoom.possiblePans(offset: leftEdge, scale: 2, content: card, container: phone), [false, true, true, true])
        // At 1.2× the card is shorter than the screen: no vertical pans.
        XCTAssertEqual(ViewerZoom.possiblePans(offset: .zero, scale: 1.2, content: card, container: phone), [true, true, false, false])
    }

    // MARK: Pager

    func testASwipePastHalfTheWidthOrAFlingTurnsThePage() {
        let width: CGFloat = 393
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 0, count: 3, dragX: -250, velocityX: 0, width: width, flingVelocity: 400), 1)
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 1, count: 3, dragX: 250, velocityX: 0, width: width, flingVelocity: 400), 0)
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 0, count: 3, dragX: -40, velocityX: -900, width: width, flingVelocity: 400), 1)
        // Short and slow: stays.
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 1, count: 3, dragX: -100, velocityX: -100, width: width, flingVelocity: 400), 1)
        // A fling against the drag does not turn it.
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 1, count: 3, dragX: -40, velocityX: 900, width: width, flingVelocity: 400), 1)
    }

    func testThePagerStopsAtTheFirstAndLastPage() {
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 0, count: 3, dragX: 300, velocityX: 2000, width: 393, flingVelocity: 400), 0)
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 2, count: 3, dragX: -300, velocityX: -2000, width: 393, flingVelocity: 400), 2)
        XCTAssertEqual(ViewerZoom.pageAfterSwipe(page: 0, count: 0, dragX: -300, velocityX: 0, width: 393, flingVelocity: 400), 0)
    }

    func testThePagerResistsPastItsEnds() {
        XCTAssertEqual(ViewerZoom.pagerOffset(dragX: -100, page: 0, count: 3), -100)
        XCTAssertEqual(ViewerZoom.pagerOffset(dragX: 100, page: 0, count: 3), 30, accuracy: 0.001)
        XCTAssertEqual(ViewerZoom.pagerOffset(dragX: -100, page: 2, count: 3), -30, accuracy: 0.001)
        XCTAssertEqual(ViewerZoom.pagerOffset(dragX: 100, page: 2, count: 3), 100)
        // A single image resists both ways.
        XCTAssertEqual(ViewerZoom.pagerOffset(dragX: 100, page: 0, count: 1), 30, accuracy: 0.001)
    }

    // MARK: Gesture arbitration (Android detectViewerGestures)

    func testAOneFingerDragIsReadByZoomAndDirection() {
        let vertical = CGSize(width: 3, height: 20)
        let sideways = CGSize(width: 20, height: 3)
        XCTAssertEqual(ViewerGestureMode.decide(translation: vertical, zoomed: false, pages: 3, foilHeld: false), .dismiss)
        XCTAssertEqual(ViewerGestureMode.decide(translation: sideways, zoomed: false, pages: 3, foilHeld: false), .page)
        XCTAssertEqual(ViewerGestureMode.decide(translation: sideways, zoomed: false, pages: 1, foilHeld: false), .ignored)
        // Zoomed, every direction pans.
        XCTAssertEqual(ViewerGestureMode.decide(translation: vertical, zoomed: true, pages: 3, foilHeld: false), .transform)
        XCTAssertEqual(ViewerGestureMode.decide(translation: sideways, zoomed: true, pages: 3, foilHeld: false), .transform)
        // The foil light's touch and hold has the finger.
        XCTAssertEqual(ViewerGestureMode.decide(translation: vertical, zoomed: true, pages: 3, foilHeld: true), .ignored)
    }
}
