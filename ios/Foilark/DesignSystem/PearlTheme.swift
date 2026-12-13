// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Spacing steps (ADR 0014), from `Spacing` in `ui/theme/Dimens.kt`. Android's `dp` are SwiftUI points. Use these
/// instead of loose numbers, so screens line up.
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    /// Side padding of a screen (22 px in the study's 360 px phone).
    static let gutter: CGFloat = 20

    /// The smallest height or width of anything tappable.
    static let touchTarget: CGFloat = 48

    /// Thickness of the foil edge on the featured set cover.
    static let foilEdge: CGFloat = 4
}

/// Pearl corner radii (ADR 0014), from `PearlShapes` in `Dimens.kt`: slots 5, chips and card images 7, buttons and
/// fields 10, the featured set cover and cards 14, sheets 22.
enum PearlShapes {
    static let extraSmall: CGFloat = 5
    static let small: CGFloat = 7
    static let medium: CGFloat = 10
    static let large: CGFloat = 14
    static let extraLarge: CGFloat = 22
}

extension RoundedRectangle {
    /// A Pearl corner: circular, like Compose's `RoundedCornerShape`.
    static func pearl(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .circular)
    }
}
