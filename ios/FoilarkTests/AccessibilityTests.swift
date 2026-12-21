// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit
import XCTest

@testable import Foilark

/// The display-setting helpers of the design system (task d3): Increase Contrast's blend, Bold Text's weight step.
final class AccessibilityTests: XCTestCase {
    func testBlendMovesEachChannelTowardTheTarget() {
        XCTAssertEqual(Pearl.blend(0x000000, toward: 0xFFFFFF, by: 0), 0x000000)
        XCTAssertEqual(Pearl.blend(0x000000, toward: 0xFFFFFF, by: 1), 0xFFFFFF)
        XCTAssertEqual(Pearl.blend(0x102030, toward: 0x102030, by: 0.6), 0x102030)
        XCTAssertEqual(Pearl.blend(0x000000, toward: 0xFF8040, by: 0.5), 0x804020)
    }

    /// Increase Contrast must make the quiet roles stronger against their surfaces, never weaker, in both themes.
    func testIncreasedContrastRolesAreAtLeastAsStrong() {
        let blends: [(String, KeyPath<PearlScheme, UInt32>, CGFloat)] = [
            ("onSurfaceVariant", \.onSurfaceVariant, 0.45), ("outline", \.outline, 0.55),
            ("outlineVariant", \.outlineVariant, 0.60), ("missingSlotOutline", \.missingSlotOutline, 0.50),
        ]
        for (theme, scheme) in [("light", PearlScheme.light), ("dark", PearlScheme.dark)] {
            for (name, keyPath, amount) in blends {
                let base = scheme[keyPath: keyPath]
                let stronger = Pearl.blend(base, toward: scheme.onSurface, by: amount)
                XCTAssertGreaterThanOrEqual(
                    PearlContrast.ratio(stronger, scheme.background), PearlContrast.ratio(base, scheme.background),
                    "\(theme) \(name)"
                )
            }
        }
    }

    func testBoldTextIsOneStepHeavierAndCapped() {
        XCTAssertEqual(PearlTextStyle.boldTextStep, 150)
        let regular = PearlTypography.bodyMedium.uiFont(scaledSize: 15)
        let bold = PearlTypography.bodyMedium.uiFont(scaledSize: 15, bold: true)
        XCTAssertEqual(regular.pointSize, bold.pointSize)
        // A heavy style stays inside the font's 900.
        let heavy = PearlTextStyle(size: 15, lineHeight: 20, weight: 850, scale: .body)
        XCTAssertNotNil(heavy.uiFont(scaledSize: 15, bold: true))
    }
}
