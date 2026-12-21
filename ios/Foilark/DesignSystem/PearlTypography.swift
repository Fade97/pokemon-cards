// SPDX-License-Identifier: GPL-3.0-or-later
import CoreText
import SwiftUI
import UIKit

/// Schibsted Grotesk (SIL OFL 1.1, `Resources/Fonts/OFL.txt`): one variable font file, wght 400–900, registered through
/// `UIAppFonts`. Each weight is a variation of it, as on Android (`Type.kt`).
enum PearlFonts {
    static let fileName = "SchibstedGrotesk-Variable"
    static let familyName = "Schibsted Grotesk"
    static let postScriptName = "SchibstedGrotesk-Regular"

    /// Pearl's heading weight: between semibold and bold, as in the study (`font-weight: 650`).
    static let headingWeight: CGFloat = 650

    /// 'wght' as a four-character axis code.
    private static let weightAxis = 0x7767_6874

    /// `UIAppFonts` registers the file at launch. This registers it again from the bundle for hosts that did not (a
    /// preview, a test bundle without the app as host); registering twice only reports an error, which is ignored.
    private static let registration: Void = {
        for subdirectory in [nil, "Fonts"] as [String?] {
            if let url = Bundle.main.url(forResource: fileName, withExtension: "ttf", subdirectory: subdirectory) {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                return
            }
        }
    }()

    /// Whether the bundled font could be loaded; false falls back to the system font.
    static var isAvailable: Bool {
        _ = registration
        return UIFont(name: postScriptName, size: 12) != nil
    }

    /// The font at `size` with `weight` on the wght axis; `tabular` turns on fixed-width figures (OpenType `tnum`).
    static func uiFont(size: CGFloat, weight: CGFloat, tabular: Bool = false) -> UIFont {
        _ = registration
        guard UIFont(name: postScriptName, size: size) != nil else {
            return UIFont.systemFont(ofSize: size, weight: systemWeight(weight))
        }
        var attributes: [UIFontDescriptor.AttributeName: Any] = [
            .name: postScriptName,
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [
                NSNumber(value: weightAxis): NSNumber(value: Double(weight))
            ],
        ]
        if tabular {
            // CoreText maps "number spacing: monospaced" (6, 0) to `tnum` for OpenType fonts.
            attributes[.featureSettings] = [
                [
                    UIFontDescriptor.FeatureKey.type: 6,
                    UIFontDescriptor.FeatureKey.selector: 0,
                ]
            ]
        }
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: attributes), size: size)
    }

    private static func systemWeight(_ weight: CGFloat) -> UIFont.Weight {
        switch weight {
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<625: return .semibold
        case ..<750: return .bold
        default: return .heavy
        }
    }
}

/// Which iOS text style a Pearl style scales with, so it follows Dynamic Type like the system's own sizes
/// (Android scales all `sp` by one factor).
enum PearlTextScale: Sendable {
    case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption

    var textStyle: Font.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .body: return .body
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption
        }
    }
}

/// One entry of the Pearl type scale (ADR 0014): size and line height in points at the default text size, weight on the
/// wght axis, tracking in em. Apply with `.pearlText(.bodyMedium)`.
struct PearlTextStyle: Sendable {
    let size: CGFloat
    let lineHeight: CGFloat
    let weight: CGFloat
    /// Letter spacing in em (`-0.04` is tight).
    let tracking: CGFloat
    let scale: PearlTextScale
    var tabular = false

    init(size: CGFloat, lineHeight: CGFloat, weight: CGFloat, tracking: CGFloat = 0, scale: PearlTextScale, tabular: Bool = false) {
        self.size = size
        self.lineHeight = lineHeight
        self.weight = weight
        self.tracking = tracking
        self.scale = scale
        self.tabular = tabular
    }

    /// The same style with fixed-width figures (`TabularFigures` on Android), for collector numbers.
    var tabularFigures: PearlTextStyle {
        PearlTextStyle(size: size, lineHeight: lineHeight, weight: weight, tracking: tracking, scale: scale, tabular: true)
    }

    func withWeight(_ weight: CGFloat) -> PearlTextStyle {
        PearlTextStyle(size: size, lineHeight: lineHeight, weight: weight, tracking: tracking, scale: scale, tabular: tabular)
    }

    /// The font at an already scaled `size`. `bold` is the system's Bold Text setting (`legibilityWeight`): one step
    /// heavier on the wght axis, never past the font's 900.
    func uiFont(scaledSize: CGFloat, bold: Bool = false) -> UIFont {
        PearlFonts.uiFont(size: scaledSize, weight: bold ? min(900, weight + Self.boldTextStep) : weight, tabular: tabular)
    }

    func font(scaledSize: CGFloat, bold: Bool = false) -> Font {
        Font(uiFont(scaledSize: scaledSize, bold: bold) as CTFont)
    }

    /// What Bold Text adds to a weight (iOS makes system text about one step heavier).
    static let boldTextStep: CGFloat = 150
}

/// Pearl type scale (ADR 0014), from `PearlTypography` in `Type.kt`. Sizes are points and follow Dynamic Type. The
/// display styles carry the numbers: `displayLarge` is the collector number on the scan and detail screens, the
/// strongest type in the app; `displayMedium` is a collection value or a number over the camera. Headings use the
/// heading weight with tight tracking; body and labels stay at normal tracking.
enum PearlTypography {
    private static let heading = PearlFonts.headingWeight

    static let displayLarge = PearlTextStyle(size: 64, lineHeight: 64, weight: 700, tracking: -0.04, scale: .largeTitle)
    static let displayMedium = PearlTextStyle(size: 40, lineHeight: 42, weight: 700, tracking: -0.035, scale: .largeTitle)
    static let displaySmall = PearlTextStyle(size: 34, lineHeight: 36, weight: heading, tracking: -0.04, scale: .title)
    static let headlineLarge = PearlTextStyle(size: 30, lineHeight: 35, weight: heading, tracking: -0.035, scale: .title)
    static let headlineMedium = PearlTextStyle(size: 26, lineHeight: 31, weight: heading, tracking: -0.03, scale: .title2)
    static let headlineSmall = PearlTextStyle(size: 22, lineHeight: 28, weight: heading, tracking: -0.02, scale: .title3)
    static let titleLarge = PearlTextStyle(size: 20, lineHeight: 26, weight: heading, tracking: -0.02, scale: .title3)
    static let titleMedium = PearlTextStyle(size: 16, lineHeight: 22, weight: 600, tracking: -0.01, scale: .headline)
    static let titleSmall = PearlTextStyle(size: 14, lineHeight: 20, weight: 600, scale: .subheadline)
    static let bodyLarge = PearlTextStyle(size: 16, lineHeight: 24, weight: 400, scale: .body)
    static let bodyMedium = PearlTextStyle(size: 15, lineHeight: 22, weight: 400, scale: .body)
    static let bodySmall = PearlTextStyle(size: 13, lineHeight: 18, weight: 400, scale: .footnote)
    static let labelLarge = PearlTextStyle(size: 15, lineHeight: 20, weight: 600, scale: .callout)
    static let labelMedium = PearlTextStyle(size: 13, lineHeight: 18, weight: 500, scale: .footnote)
    static let labelSmall = PearlTextStyle(size: 12, lineHeight: 16, weight: 500, scale: .caption)

    /// The wordmark: lower-case "foilark" in the heading weight, tightly tracked, as in the study.
    static let wordmark = PearlTextStyle(size: 24, lineHeight: 28, weight: heading, tracking: -0.04, scale: .title2)
}

extension PearlTextStyle {
    static let displayLarge = PearlTypography.displayLarge
    static let displayMedium = PearlTypography.displayMedium
    static let displaySmall = PearlTypography.displaySmall
    static let headlineLarge = PearlTypography.headlineLarge
    static let headlineMedium = PearlTypography.headlineMedium
    static let headlineSmall = PearlTypography.headlineSmall
    static let titleLarge = PearlTypography.titleLarge
    static let titleMedium = PearlTypography.titleMedium
    static let titleSmall = PearlTypography.titleSmall
    static let bodyLarge = PearlTypography.bodyLarge
    static let bodyMedium = PearlTypography.bodyMedium
    static let bodySmall = PearlTypography.bodySmall
    static let labelLarge = PearlTypography.labelLarge
    static let labelMedium = PearlTypography.labelMedium
    static let labelSmall = PearlTypography.labelSmall
    static let wordmark = PearlTypography.wordmark
}

/// Gives a view a Pearl text style: Schibsted Grotesk at the scaled size, weight, tracking, and the style's line
/// height (a line takes exactly `lineHeight`, as Compose lays it out).
struct PearlTextModifier: ViewModifier {
    private let style: PearlTextStyle
    @ScaledMetric private var size: CGFloat
    @ScaledMetric private var lineHeight: CGFloat
    @Environment(\.legibilityWeight) private var legibilityWeight

    init(_ style: PearlTextStyle) {
        self.style = style
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.scale.textStyle)
        _lineHeight = ScaledMetric(wrappedValue: style.lineHeight, relativeTo: style.scale.textStyle)
    }

    func body(content: Content) -> some View {
        let uiFont = style.uiFont(scaledSize: size, bold: legibilityWeight == .bold)
        let extra = lineHeight - uiFont.lineHeight
        content
            .font(Font(uiFont as CTFont))
            .tracking(style.tracking * size)
            .lineSpacing(extra)
            // Text takes the lines it needs at the given width, as in Compose; never truncated by the height a stack offers.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, extra / 2)
    }
}

extension View {
    /// `Text("…").pearlText(.bodyMedium)`.
    func pearlText(_ style: PearlTextStyle) -> some View {
        modifier(PearlTextModifier(style))
    }
}
