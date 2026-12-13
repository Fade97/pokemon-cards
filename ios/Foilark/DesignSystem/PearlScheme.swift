// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Every Pearl colour role as a plain `0xRRGGBB` value, light and night. Pure data (no UIKit), so the contrast
/// tests can check it. Ported from `LightColors` / `DarkColors` (Material roles) and `LightExtraColors` /
/// `DarkExtraColors` in `ui/theme/Color.kt` and `ExtraColors.kt` (ADR 0014). The role names are Material's, as on
/// Android, so a screen ported from Kotlin keeps its `colorScheme.xyz` name.
struct PearlScheme: Sendable {
    // Material roles
    let primary: UInt32
    let onPrimary: UInt32
    let primaryContainer: UInt32
    let onPrimaryContainer: UInt32
    let inversePrimary: UInt32
    let secondary: UInt32
    let onSecondary: UInt32
    let secondaryContainer: UInt32
    let onSecondaryContainer: UInt32
    let tertiary: UInt32
    let onTertiary: UInt32
    let tertiaryContainer: UInt32
    let onTertiaryContainer: UInt32
    let background: UInt32
    let onBackground: UInt32
    let surface: UInt32
    let onSurface: UInt32
    let surfaceVariant: UInt32
    let onSurfaceVariant: UInt32
    let inverseSurface: UInt32
    let inverseOnSurface: UInt32
    let error: UInt32
    let onError: UInt32
    let errorContainer: UInt32
    let onErrorContainer: UInt32
    let outline: UInt32
    let outlineVariant: UInt32
    let surfaceBright: UInt32
    let surfaceDim: UInt32
    let surfaceContainerLowest: UInt32
    let surfaceContainerLow: UInt32
    let surfaceContainer: UInt32
    let surfaceContainerHigh: UInt32
    let surfaceContainerHighest: UInt32

    // LumifoilColors (ExtraColors.kt)
    /// A price that went up.
    let positive: UInt32
    /// Fill of the Foilark mark next to the wordmark.
    let mark: UInt32
    /// Keyboard focus ring; kept apart from sea-glass so focus never looks selected.
    let focusRing: UInt32
    /// The four stops of the one foil edge (ADR 0014).
    let foil: [UInt32]
    /// An owned checklist slot: solid fill and its number.
    let ownedSlot: UInt32
    let onOwnedSlot: UInt32
    /// A missing slot: hollow outline and its number.
    let missingSlotOutline: UInt32
    let onMissingSlot: UInt32
}

extension PearlScheme {
    /// Pearl daylight (`PearlLight` + `LightColors` + `LightExtraColors`).
    static let light = PearlScheme(
        primary: 0x356C6C,
        onPrimary: 0xFFFFFF,
        primaryContainer: 0xDFEDEB,
        onPrimaryContainer: 0x173F3E,
        inversePrimary: 0x8CCBC2,
        secondary: 0x4D7779,
        onSecondary: 0xFFFFFF,
        secondaryContainer: 0xDFEDEB,
        onSecondaryContainer: 0x173F3E,
        tertiary: 0x8A5A12,
        onTertiary: 0xFFFFFF,
        tertiaryContainer: 0xF8EBD5,
        onTertiaryContainer: 0x5A3A06,
        background: 0xFAFBFC,
        onBackground: 0x26353C,
        surface: 0xFAFBFC,
        onSurface: 0x26353C,
        surfaceVariant: 0xE7ECEF,
        onSurfaceVariant: 0x5E6A72,
        inverseSurface: 0x26353C,
        inverseOnSurface: 0xEEF2F4,
        error: 0xB3261E,
        onError: 0xFFFFFF,
        errorContainer: 0xF9DEDC,
        onErrorContainer: 0x601410,
        outline: 0x78858B,
        outlineVariant: 0xD9E1E5,
        surfaceBright: 0xFFFFFF,
        surfaceDim: 0xE0E7E9,
        surfaceContainerLowest: 0xFFFFFF,
        surfaceContainerLow: 0xF4F6F8,
        surfaceContainer: 0xEEF2F4,
        surfaceContainerHigh: 0xE7ECEF,
        surfaceContainerHighest: 0xE0E7E9,
        positive: 0x39705B,
        mark: 0x356C6C,
        focusRing: 0x3D63C4,
        foil: [0x94CCC0, 0xBDD7E1, 0xC7B5D8, 0xE7C7B5],
        ownedSlot: 0x356C6C,
        onOwnedSlot: 0xFFFFFF,
        missingSlotOutline: 0x78858B,
        onMissingSlot: 0x5E6A72
    )

    /// Pearl at night (`PearlDark` + `DarkColors` + `DarkExtraColors`): its own design, not daylight inverted.
    static let dark = PearlScheme(
        primary: 0x8CCBC2,
        onPrimary: 0x0B3533,
        primaryContainer: 0x1F4644,
        onPrimaryContainer: 0xBFE6E0,
        inversePrimary: 0x356C6C,
        secondary: 0x9DC1C2,
        onSecondary: 0x143435,
        secondaryContainer: 0x1F4644,
        onSecondaryContainer: 0xBFE6E0,
        tertiary: 0xE9BE78,
        onTertiary: 0x422B00,
        tertiaryContainer: 0x4F3A12,
        onTertiaryContainer: 0xFADDAD,
        background: 0x111718,
        onBackground: 0xE2E9EB,
        surface: 0x111718,
        onSurface: 0xE2E9EB,
        surfaceVariant: 0x222B2C,
        onSurfaceVariant: 0xA3B0B5,
        inverseSurface: 0xE2E9EB,
        inverseOnSurface: 0x26353C,
        error: 0xF2B8B5,
        onError: 0x601410,
        errorContainer: 0x5A2220,
        onErrorContainer: 0xF9DEDC,
        outline: 0x738287,
        outlineVariant: 0x2F3A3C,
        surfaceBright: 0x313B3C,
        surfaceDim: 0x111718,
        surfaceContainerLowest: 0x0C1112,
        surfaceContainerLow: 0x161D1E,
        surfaceContainer: 0x1B2324,
        surfaceContainerHigh: 0x222B2C,
        surfaceContainerHighest: 0x2A3435,
        positive: 0x86C9A6,
        mark: 0x8CCBC2,
        focusRing: 0xA9BFF5,
        foil: [0x6FA99E, 0x8DAAB6, 0x9F8DB3, 0xBC9A88],
        ownedSlot: 0x8CCBC2,
        onOwnedSlot: 0x0B3533,
        missingSlotOutline: 0x738287,
        onMissingSlot: 0xA3B0B5
    )
}

/// WCAG relative luminance and contrast of `0xRRGGBB` colours, for the contrast tests (`PearlContrastTest.kt`).
enum PearlContrast {
    static func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((hex >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
