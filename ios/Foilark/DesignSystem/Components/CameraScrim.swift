// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The dark ground behind text over the camera picture (`PearlCamera.scrim`, 75 % black). With Reduce Transparency on
/// (Settings → Accessibility → Display & Text Size) it is the opaque camera ground instead, so the text never depends on
/// what the camera happens to see behind it.
struct CameraScrimModifier<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.background(reduceTransparency ? PearlCamera.background : PearlCamera.scrim, in: shape)
    }
}

extension View {
    /// `.background(PearlCamera.scrim, in: shape)` that turns opaque with Reduce Transparency.
    func cameraScrim<S: Shape>(in shape: S) -> some View {
        modifier(CameraScrimModifier(shape: shape))
    }
}
