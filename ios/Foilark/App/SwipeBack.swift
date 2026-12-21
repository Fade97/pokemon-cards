// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

/// The pushed screens draw their own Pearl bar and hide the system navigation bar (`.toolbar(.hidden, for:
/// .navigationBar)`), which also turns off UIKit's edge swipe back. Taking over the gesture's delegate brings it back:
/// it may start whenever there is a screen to go back to, as with a visible bar.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        return viewControllers.count > 1 && transitionCoordinator == nil
    }
}
