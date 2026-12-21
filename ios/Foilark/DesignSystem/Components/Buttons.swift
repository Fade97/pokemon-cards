// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

// Pearl buttons (ADR 0014), from `Buttons.kt`. One solid sea-glass button per screen for the main task, outlined
// buttons for the others, text buttons for small inline actions. All are at least 48 pt high, use the medium (10 pt)
// corner, show the focus ring, and dim with Material's disabled roles (content 38 %, container 12 % of onSurface). No
// gradients or shimmer on controls: the foil is only on the featured set cover.

private let buttonHorizontalPadding: CGFloat = 20
private let buttonVerticalPadding: CGFloat = 12

/// A text with an optional leading icon, the content of the filled and outlined buttons.
private struct PearlButtonLabel: View {
    let text: String
    let icon: PearlIcon?

    var body: some View {
        HStack(spacing: Spacing.sm) {
            if let icon {
                PearlIconView(icon, size: 18)
            }
            Text(text)
                .pearlText(.labelLarge)
                .multilineTextAlignment(.center)
        }
    }
}

private extension Color {
    /// Material's disabled content colour.
    static var pearlDisabledContent: Color { Pearl.onSurface.opacity(0.38) }
    /// Material's disabled container colour.
    static var pearlDisabledContainer: Color { Pearl.onSurface.opacity(0.12) }
}

struct PearlFilledButtonStyle: ButtonStyle {
    var fillWidth = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let content: Color = isEnabled ? Pearl.onPrimary : .pearlDisabledContent
        configuration.label
            .foregroundStyle(content)
            .padding(.horizontal, buttonHorizontalPadding)
            .padding(.vertical, buttonVerticalPadding)
            // A button takes the line at the accessibility sizes, so its label wraps by words, not by letters.
            .frame(maxWidth: fillWidth || typeSize.isAccessibilitySize ? CGFloat.infinity : nil)
            .frame(minHeight: Spacing.touchTarget)
            .background(isEnabled ? Pearl.primary : Color.pearlDisabledContainer, in: shape)
            .overlay(shape.fill(content.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(shape)
            .focusRing(shape)
    }
}

struct PearlOutlinedButtonStyle: ButtonStyle {
    var fillWidth = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let content: Color = isEnabled ? Pearl.primary : .pearlDisabledContent
        // Control boundaries use the outline role (3:1); outlineVariant stays for dividers (#221).
        let border: Color = isEnabled ? Pearl.outline : .pearlDisabledContainer
        configuration.label
            .foregroundStyle(content)
            .padding(.horizontal, buttonHorizontalPadding)
            .padding(.vertical, buttonVerticalPadding)
            // A button takes the line at the accessibility sizes, so its label wraps by words, not by letters.
            .frame(maxWidth: fillWidth || typeSize.isAccessibilitySize ? CGFloat.infinity : nil)
            .frame(minHeight: Spacing.touchTarget)
            .overlay(shape.strokeBorder(border, lineWidth: 1))
            .overlay(shape.fill(content.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(shape)
            .focusRing(shape)
    }
}

/// The main action of a screen, e.g. "Add a copy". `fillWidth` is Android's `Modifier.fillMaxWidth()`.
struct PrimaryButton: View {
    private let text: String
    private let icon: PearlIcon?
    private let enabled: Bool
    private let fillWidth: Bool
    private let action: () -> Void

    init(_ text: String, icon: PearlIcon? = nil, enabled: Bool = true, fillWidth: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.icon = icon
        self.enabled = enabled
        self.fillWidth = fillWidth
        self.action = action
    }

    var body: some View {
        Button(action: action) { PearlButtonLabel(text: text, icon: icon) }
            .buttonStyle(PearlFilledButtonStyle(fillWidth: fillWidth))
            .focusEffectDisabled()
            .disabled(!enabled)
    }
}

/// A further action next to or below the primary one. Sea-glass text on a quiet outline.
struct SecondaryButton: View {
    private let text: String
    private let icon: PearlIcon?
    private let enabled: Bool
    private let fillWidth: Bool
    private let action: () -> Void

    init(_ text: String, icon: PearlIcon? = nil, enabled: Bool = true, fillWidth: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.icon = icon
        self.enabled = enabled
        self.fillWidth = fillWidth
        self.action = action
    }

    var body: some View {
        Button(action: action) { PearlButtonLabel(text: text, icon: icon) }
            .buttonStyle(PearlOutlinedButtonStyle(fillWidth: fillWidth))
            .focusEffectDisabled()
            .disabled(!enabled)
    }
}

/// A text button's own start padding (Material's 12); `TextAction` with `alignToText`, or a row of them, moves back by it.
let TextActionInset: CGFloat = 12

struct PearlTextButtonStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let content: Color = isEnabled ? tint : .pearlDisabledContent
        configuration.label
            .foregroundStyle(content)
            .padding(.horizontal, TextActionInset)
            .padding(.vertical, Spacing.sm)
            .frame(minWidth: 58, minHeight: Spacing.touchTarget)
            .overlay(shape.fill(content.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(shape)
            .focusRing(shape)
    }
}

/// A small inline action such as Undo or Show all. `accessibilityLabel` gives VoiceOver a fuller name when the visible
/// word is short (it must start with the visible text, so Voice Control still finds it). `destructive` shows the text
/// in the error colour, for actions like "Delete collection"; the word itself must still say what happens. `muted` is
/// a quiet action in the muted text colour. `alignToText` shifts the button by its inner padding, so a link under a
/// text column starts on that column's edge. `external` marks a link that leaves the app (a market page, a website).
struct TextAction: View {
    private let text: String
    private let enabled: Bool
    private let accessibilityText: String?
    private let destructive: Bool
    private let muted: Bool
    private let alignToText: Bool
    private let external: Bool
    private let action: () -> Void
    @ScaledMetric(relativeTo: .callout) private var markSize: CGFloat = 15

    init(
        _ text: String,
        enabled: Bool = true,
        accessibilityLabel: String? = nil,
        destructive: Bool = false,
        muted: Bool = false,
        alignToText: Bool = false,
        external: Bool = false,
        action: @escaping () -> Void
    ) {
        self.text = text
        self.enabled = enabled
        self.accessibilityText = accessibilityLabel
        self.destructive = destructive
        self.muted = muted
        self.alignToText = alignToText
        self.external = external
        self.action = action
    }

    private var tint: Color {
        if destructive { return Pearl.error }
        if muted { return Pearl.onSurfaceVariant }
        return Pearl.primary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Text(text)
                    .pearlText(.labelLarge)
                    .multilineTextAlignment(.center)
                if external {
                    // The mark sits right after the last word, like the inline mark on Android.
                    Text("\u{00A0}").pearlText(.labelLarge)
                    PearlIconView(.openInNew, size: markSize)
                }
            }
        }
        .buttonStyle(PearlTextButtonStyle(tint: tint))
        .focusEffectDisabled()
        .disabled(!enabled)
        .offset(x: alignToText ? -TextActionInset : 0)
        .accessibilityLabel(accessibilityText ?? text)
        .accessibilityAddTraits(external ? .isLink : [])
    }
}

struct PearlIconButtonStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let content: Color = isEnabled ? tint : .pearlDisabledContent
        configuration.label
            .foregroundStyle(content)
            .frame(width: Spacing.touchTarget, height: Spacing.touchTarget)
            .overlay(Circle().fill(content.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(Circle())
            .focusRing(Circle())
    }
}

/// An icon button of 48 pt for an app bar (`IconButton`). Needs an accessibility label.
struct PearlIconButton: View {
    private let icon: PearlIcon
    private let label: String
    private let tint: Color
    private let action: () -> Void

    init(_ icon: PearlIcon, label: String, tint: Color = Pearl.onSurfaceVariant, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) { PearlIconView(icon) }
            .buttonStyle(PearlIconButtonStyle(tint: tint))
            .focusEffectDisabled()
            .accessibilityLabel(label)
    }
}

/// Back arrow for a bar. Does the same as the system back gesture; `action` usually pops the navigation stack.
struct BackButton: View {
    private let label: String
    private let action: () -> Void

    init(accessibilityLabel: String = String(localized: "action_back"), action: @escaping () -> Void) {
        self.label = accessibilityLabel
        self.action = action
    }

    var body: some View {
        PearlIconButton(.arrowBack, label: label, tint: Pearl.onSurface, action: action)
    }
}

struct PearlCapsuleOutlinedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let content: Color = isEnabled ? Pearl.primary : .pearlDisabledContent
        configuration.label
            .foregroundStyle(content)
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .frame(minHeight: Spacing.touchTarget)
            .overlay(Capsule().strokeBorder(isEnabled ? Pearl.outline : Color.pearlDisabledContainer, lineWidth: 1))
            .overlay(Capsule().fill(content.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(Capsule())
            .focusRing(Capsule())
    }
}

/// The header shortcut (ADR 0014): it always opens **scanning**, and says so with the scan icon and the word "Scan".
/// Never a bare plus, which could mean "add manually", "new collection" or "scan".
struct ScanShortcut: View {
    private let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    init(action: @escaping () -> Void) {
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                PearlIconView(.navScan, size: 20)
                // At the accessibility sizes the word wrapped to "Sc / an" in the bar: the icon alone, still named.
                if !typeSize.isAccessibilitySize {
                    Text(String(localized: "shortcut_scan")).pearlText(.labelLarge)
                }
            }
        }
        .buttonStyle(PearlCapsuleOutlinedButtonStyle())
        .focusEffectDisabled()
        .accessibilityLabel(String(localized: "shortcut_scan"))
        .padding(.horizontal, Spacing.xs)
        .accessibilityIdentifier("scanShortcut")
    }
}
