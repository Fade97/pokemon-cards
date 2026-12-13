// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// Pearl tokens, ported from `PearlLight` / `PearlDark` in
/// `android/app/src/main/java/de/fabianduerkop/cardindex/ui/theme/Color.kt` (ADR 0014).
/// Each colour follows the system light/dark appearance. Task 3.1 grows this into the full design system.
enum Pearl {
    static let paper = dynamic(light: 0xFAFBFC, dark: 0x111718)
    static let raised = dynamic(light: 0xEEF2F4, dark: 0x1B2324)
    static let ink = dynamic(light: 0x26353C, dark: 0xE2E9EB)
    static let sub = dynamic(light: 0x5E6A72, dark: 0xA3B0B5)
    static let line = dynamic(light: 0xD9E1E5, dark: 0x2F3A3C)
    static let seaGlass = dynamic(light: 0x356C6C, dark: 0x8CCBC2)
    static let selection = dynamic(light: 0xDFEDEB, dark: 0x1F4644)
    static let onSelection = dynamic(light: 0x173F3E, dark: 0xBFE6E0)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
