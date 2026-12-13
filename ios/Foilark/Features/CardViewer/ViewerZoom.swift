// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

/// The geometry of the card viewer (#166, Android `ui/components/ViewerZoom.kt`), kept free of SwiftUI state so it can
/// be tested on its own. Offsets are translations of the image's centre from the container's centre, in points; scale 1
/// is the image fitted to the screen.
enum ViewerZoom {
    static let minScale: CGFloat = 1

    /// About 3× the 600 px CDN image on a phone, enough to read the attack text and the set symbol.
    static let maxScale: CGFloat = 5

    /// Where a double tap zooms to from the fitted image.
    static let doubleTapScale: CGFloat = 2.5

    /// Above this the image counts as zoomed: pan instead of swipe-to-close and paging.
    private static let zoomedEpsilon: CGFloat = 0.01

    /// A swipe down further than this fraction of the screen height closes the viewer.
    static let dismissFraction: CGFloat = 0.15
    private static let minBackdropAlpha: CGFloat = 0.35

    static func isZoomed(_ scale: CGFloat) -> Bool { scale > minScale + zoomedEpsilon }

    static func clampScale(_ scale: CGFloat) -> CGFloat { min(max(scale, minScale), maxScale) }

    /// A double tap zooms in from the fitted image and back out from any zoom.
    static func doubleTapTarget(_ scale: CGFloat) -> CGFloat { isZoomed(scale) ? minScale : doubleTapScale }

    /// The size of an image of `intrinsic` size fitted inside `container` (aspect fit), at scale 1.
    static func fit(_ intrinsic: CGSize?, in container: CGSize) -> CGSize {
        // Unknown while loading, or without a usable size: fill the container.
        guard let intrinsic, intrinsic.width.isFinite, intrinsic.height.isFinite, intrinsic.width > 0, intrinsic.height > 0 else {
            return container
        }
        let ratio = min(container.width / intrinsic.width, container.height / intrinsic.height)
        return CGSize(width: intrinsic.width * ratio, height: intrinsic.height * ratio)
    }

    /// Keeps the zoomed image over the screen: it can move only as far as it overhangs the container on each axis, so
    /// no empty gap opens at an edge. An image smaller than the container on an axis stays centred on it.
    static func clampOffset(_ offset: CGPoint, scale: CGFloat, content: CGSize, container: CGSize) -> CGPoint {
        let maxX = max(0, (content.width * scale - container.width) / 2)
        let maxY = max(0, (content.height * scale - container.height) / 2)
        return CGPoint(x: min(max(offset.x, -maxX), maxX), y: min(max(offset.y, -maxY), maxY))
    }

    /// The offset after zooming from `scale` to `newScale` around `focus` (relative to the container's centre), so the
    /// point under the fingers or the double tap stays where it is.
    static func zoomAround(_ offset: CGPoint, scale: CGFloat, newScale: CGFloat, focus: CGPoint) -> CGPoint {
        let factor = newScale / scale
        return CGPoint(x: focus.x - (focus.x - offset.x) * factor, y: focus.y - (focus.y - offset.y) * factor)
    }

    /// Whether a released swipe-down closes the viewer: dragged further than `dismissFraction` of the screen height, or
    /// flung downwards faster than `flingVelocity` (pt/s) after moving at all. An upward fling never closes it.
    static func shouldDismiss(dragY: CGFloat, velocityY: CGFloat, height: CGFloat, flingVelocity: CGFloat) -> Bool {
        guard dragY > 0 else { return false }
        return dragY > height * dismissFraction || velocityY > flingVelocity
    }

    /// The backdrop fades as the card is dragged down, so it is clear that letting go closes the viewer.
    static func backdropAlpha(dragY: CGFloat, height: CGFloat) -> CGFloat {
        guard height > 0 else { return 1 }
        let progress = min(max(abs(dragY) / (height * dismissFraction * 2), 0), 1)
        return 1 - progress * (1 - minBackdropAlpha)
    }

    /// The quarter-screen pan steps of the VoiceOver actions and the arrow keys, in the order left, right, up, down:
    /// "show more to the left" moves the image right.
    static func panSteps(container: CGSize) -> [CGPoint] {
        [
            CGPoint(x: container.width / 4, y: 0),
            CGPoint(x: -container.width / 4, y: 0),
            CGPoint(x: 0, y: container.height / 4),
            CGPoint(x: 0, y: -container.height / 4),
        ]
    }

    /// Which of `panSteps` would still move the image (Android's `canPan` mask), so no action reports a move at an edge.
    static func possiblePans(offset: CGPoint, scale: CGFloat, content: CGSize, container: CGSize) -> [Bool] {
        panSteps(container: container).map { step in
            let moved = CGPoint(x: offset.x + step.x, y: offset.y + step.y)
            return clampOffset(moved, scale: scale, content: content, container: container) != offset
        }
    }

    // MARK: Pager (the sideways swipe between images; Android's HorizontalPager)

    /// A sideways swipe further than this fraction of the width turns the page.
    static let pageTurnFraction: CGFloat = 0.5

    /// How far past the first or last page the pager still follows the finger, as a fraction of the drag.
    static let pagerEdgeResistance: CGFloat = 0.3

    /// The page after a released sideways swipe of `dragX` (negative: to the left, towards the next page).
    static func pageAfterSwipe(page: Int, count: Int, dragX: CGFloat, velocityX: CGFloat, width: CGFloat, flingVelocity: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        var target = page
        if dragX < -width * pageTurnFraction || (dragX < 0 && velocityX < -flingVelocity) {
            target = page + 1
        } else if dragX > width * pageTurnFraction || (dragX > 0 && velocityX > flingVelocity) {
            target = page - 1
        }
        return min(max(target, 0), count - 1)
    }

    /// The pager offset for a sideways drag of `dragX`: one to one between pages, with resistance past the ends.
    static func pagerOffset(dragX: CGFloat, page: Int, count: Int) -> CGFloat {
        let pastStart = page == 0 && dragX > 0
        let pastEnd = page >= count - 1 && dragX < 0
        return pastStart || pastEnd ? dragX * pagerEdgeResistance : dragX
    }
}
