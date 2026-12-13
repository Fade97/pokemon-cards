// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// Pearl colour tokens (ADR 0014), ported from `ui/theme/Color.kt` and `ExtraColors.kt`. Each colour follows the
/// system light/dark appearance (and `.environment(\.colorScheme)` / `.preferredColorScheme`). Screens use these, never
/// a raw colour. The values live in `PearlScheme`; the names below are the Material role names Android uses, plus the
/// short Pearl names (`paper`, `raised`, `ink`, …) the skeleton already used.
enum Pearl {
    // MARK: Pearl names (kept from the skeleton)

    static let paper = role(\.background)
    static let raised = role(\.surfaceContainer)
    static let ink = role(\.onSurface)
    static let sub = role(\.onSurfaceVariant)
    static let line = role(\.outlineVariant)
    static let seaGlass = role(\.primary)
    static let selection = role(\.primaryContainer)
    static let onSelection = role(\.onPrimaryContainer)

    // MARK: Material roles (`MaterialTheme.colorScheme.*`)

    static let primary = role(\.primary)
    static let onPrimary = role(\.onPrimary)
    static let primaryContainer = role(\.primaryContainer)
    static let onPrimaryContainer = role(\.onPrimaryContainer)
    static let inversePrimary = role(\.inversePrimary)
    static let secondary = role(\.secondary)
    static let onSecondary = role(\.onSecondary)
    static let secondaryContainer = role(\.secondaryContainer)
    static let onSecondaryContainer = role(\.onSecondaryContainer)
    static let tertiary = role(\.tertiary)
    static let onTertiary = role(\.onTertiary)
    static let tertiaryContainer = role(\.tertiaryContainer)
    static let onTertiaryContainer = role(\.onTertiaryContainer)
    static let background = role(\.background)
    static let onBackground = role(\.onBackground)
    static let surface = role(\.surface)
    static let onSurface = role(\.onSurface)
    static let surfaceVariant = role(\.surfaceVariant)
    static let onSurfaceVariant = role(\.onSurfaceVariant)
    static let inverseSurface = role(\.inverseSurface)
    static let inverseOnSurface = role(\.inverseOnSurface)
    static let error = role(\.error)
    static let onError = role(\.onError)
    static let errorContainer = role(\.errorContainer)
    static let onErrorContainer = role(\.onErrorContainer)
    static let outline = role(\.outline)
    static let outlineVariant = role(\.outlineVariant)
    static let surfaceBright = role(\.surfaceBright)
    static let surfaceDim = role(\.surfaceDim)
    static let surfaceContainerLowest = role(\.surfaceContainerLowest)
    static let surfaceContainerLow = role(\.surfaceContainerLow)
    static let surfaceContainer = role(\.surfaceContainer)
    static let surfaceContainerHigh = role(\.surfaceContainerHigh)
    static let surfaceContainerHighest = role(\.surfaceContainerHighest)

    // MARK: LumifoilColors (`LumifoilTheme.colors.*`)

    /// A price that went up.
    static let positive = role(\.positive)
    /// Fill of the Foilark mark next to the wordmark.
    static let mark = role(\.mark)
    /// The keyboard focus ring around controls.
    static let focusRing = role(\.focusRing)
    /// The four stops of the one foil edge; only `FoilEdge` uses them.
    static let foil: [Color] = (0..<4).map { index in
        Pearl.dynamic(light: PearlScheme.light.foil[index], dark: PearlScheme.dark.foil[index])
    }
    static let ownedSlot = role(\.ownedSlot)
    static let onOwnedSlot = role(\.onOwnedSlot)
    static let missingSlotOutline = role(\.missingSlotOutline)
    static let onMissingSlot = role(\.onMissingSlot)

    // MARK: Helpers

    /// A colour that is `light` in the daylight appearance and `dark` at night (`0xRRGGBB`).
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    private static func role(_ keyPath: KeyPath<PearlScheme, UInt32>) -> Color {
        dynamic(light: PearlScheme.light[keyPath: keyPath], dark: PearlScheme.dark[keyPath: keyPath])
    }
}

/// Colours over the live camera image. The same in light and dark, since the preview is always a photo
/// (`CameraColors` in `ExtraColors.kt`).
enum PearlCamera {
    static let background = Color(argb: 0xFF101617)
    static let content = Color(argb: 0xFFE8EEEF)
    static let muted = Color(argb: 0xFFA7B4B8)
    /// Behind hint text, so it stays readable on a bright photo (75 % black).
    static let scrim = Color(argb: 0xBF000000)
    /// Behind small status pills.
    static let chip = Color(argb: 0x1FFFFFFF)
    /// The dashed guide where the card should go.
    static let guide = Color(argb: 0xCCFFFFFF)
    /// A detected outline that does not count yet.
    static let faint = Color(argb: 0x66FFFFFF)
    /// Live scanning is on.
    static let live = Color(argb: 0xFF62D27A)
    /// The card is read and added.
    static let done = Color(argb: 0xFF3DDC84)
    /// The card is being read.
    static let reading = Color(argb: 0xFF7FB2FF)
    /// A debug warning in the recognition lab.
    static let warning = Color(argb: 0xFFFFB020)
}

/// Energy fills for owned slots (`EnergyColors.kt`). Used only for data, never for chrome (ADR 0010). The text colour on
/// them is `PearlScheme.light.onSurface` (ink) on lightning, colourless and trainer, white on the rest.
enum EnergyColors {
    static let grass = Color(argb: 0xFF40813C)
    static let fire = Color(argb: 0xFFCD4321)
    static let water = Color(argb: 0xFF3274C6)
    static let lightning = Color(argb: 0xFFE2AE1C)
    static let psychic = Color(argb: 0xFF9555BF)
    static let fighting = Color(argb: 0xFFA66239)
    static let darkness = Color(argb: 0xFF3B4055)
    static let metal = Color(argb: 0xFF687585)
    static let dragon = Color(argb: 0xFF8A6D1E)
    static let colorless = Color(argb: 0xFFA8A196)
    static let trainer = Color(argb: 0xFF8C96A6)
    /// Text colour on a light fill (lightning, colourless, trainer): Pearl daylight ink, in both themes.
    static let inkOnFill = Color(argb: 0xFF000000 | PearlScheme.light.onSurface)
}

extension Color {
    /// `0xAARRGGBB`, as Compose's `Color(0xAARRGGBB)`.
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255,
            opacity: Double((argb >> 24) & 0xFF) / 255
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
