// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/*
 * Pearl rows for Settings and the flows reached from it (`ui/settings/SettingsRows.kt`, #100): flat on the page like the
 * study's settings, a section heading above each topic, quiet hint text, whole-row targets of at least 48 pt. Built only
 * from the shared theme and components, so they follow light, dark and the text size.
 */

/// The widest the content gets on an iPad, so rows do not stretch across the whole detail pane.
let settingsColumnWidth: CGFloat = 720

extension View {
    /// Centres the content in a column of at most `settingsColumnWidth`.
    func settingsColumn() -> some View {
        frame(maxWidth: settingsColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// One topic of Settings: a heading, then its rows (`SettingsSection`).
struct SettingsSection<Content: View>: View {
    private let title: String
    private let first: Bool
    private let content: Content

    init(_ title: String, first: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.first = first
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title, first: first)
            VStack(alignment: .leading, spacing: Spacing.sm) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Explanatory text under a section heading or a control (`SettingsHint`).
struct SettingsHint: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .pearlText(.bodySmall)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Material's switch in Pearl colours: a 52 × 32 track with a thumb that is small and outlined when off and large and
/// filled when on.
struct PearlSwitchMark: View {
    let isOn: Bool

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(isOn ? Pearl.primary : Pearl.surfaceContainerHighest)
                .overlay(Capsule().strokeBorder(isOn ? Color.clear : Pearl.outline, lineWidth: 2))
            Circle()
                .fill(isOn ? Pearl.onPrimary : Pearl.outline)
                .frame(width: isOn ? 24 : 16, height: isOn ? 24 : 16)
                .padding(.horizontal, isOn ? 4 : 8)
        }
        .frame(width: 52, height: 32)
        .pearlAnimation(value: isOn)
        .accessibilityHidden(true)
    }
}

/// A switch with its title and hint. The whole row toggles, so VoiceOver reads one control with its state
/// (`SwitchRow`). The switch sits with its title and the hint takes the full width under both: centred on the whole
/// block, the switch sat lines below its label at a large text size (#250).
struct SwitchRow: View {
    private let title: String
    private let hint: String
    private let checked: Bool
    private let onCheckedChange: (Bool) -> Void

    init(title: String, hint: String, checked: Bool, onCheckedChange: @escaping (Bool) -> Void) {
        self.title = title
        self.hint = hint
        self.checked = checked
        self.onCheckedChange = onCheckedChange
    }

    var body: some View {
        Button { onCheckedChange(!checked) } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: 0) {
                    Text(title)
                        .pearlText(.titleSmall)
                        .foregroundStyle(Pearl.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, Spacing.md)
                    PearlSwitchMark(isOn: checked)
                }
                SettingsHint(hint)
            }
            .padding(.vertical, Spacing.xs)
            .frame(minHeight: Spacing.touchTarget)
            .contentShape(Rectangle())
            .focusRing(RoundedRectangle.pearl(PearlShapes.medium))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(checked ? Text("a11y_switch_on") : Text("a11y_switch_off"))
    }
}

/// The ring of Material's radio button: 20 pt, the primary colour and a dot when selected.
struct PearlRadioMark: View {
    let selected: Bool

    var body: some View {
        Circle()
            .strokeBorder(selected ? Pearl.primary : Pearl.onSurfaceVariant, lineWidth: 2)
            .overlay(Circle().fill(selected ? Pearl.primary : Color.clear).padding(5))
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
    }
}

/// One option of a single choice, e.g. a price source with its currency below. Stacked rows instead of segments, so
/// long names never get cut at large text sizes (`ChoiceRow`).
struct ChoiceRow: View {
    private let title: String
    private let subtitle: String?
    private let selected: Bool
    private let onSelect: () -> Void

    init(_ title: String, subtitle: String?, selected: Bool, onSelect: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.selected = selected
        self.onSelect = onSelect
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: Spacing.md) {
                PearlRadioMark(selected: selected)
                VStack(alignment: .leading, spacing: 0) {
                    // The same title size as the switch rows, below the section heading (#218).
                    Text(title).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
                    if let subtitle { SettingsHint(subtitle) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Room between two-line options at a large text size, as the switch rows have (#218).
            .padding(.vertical, Spacing.xs)
            .frame(minHeight: Spacing.touchTarget)
            .contentShape(Rectangle())
            .focusRing(RoundedRectangle.pearl(PearlShapes.medium))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Material's checkbox in Pearl colours: 18 pt, a filled square with a tick when checked.
struct PearlCheckboxMark: View {
    let checked: Bool

    var body: some View {
        RoundedRectangle.pearl(2)
            .fill(checked ? Pearl.primary : Color.clear)
            .overlay(RoundedRectangle.pearl(2).strokeBorder(checked ? Color.clear : Pearl.onSurfaceVariant, lineWidth: 2))
            .overlay {
                if checked { PearlIconView(.check, size: 14).foregroundStyle(Pearl.onPrimary) }
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }
}

/// A check box with its text, the whole row toggling (Android's `toggleable` row with a `Checkbox`).
struct CheckboxRow: View {
    private let text: String
    private let checked: Bool
    private let onCheckedChange: (Bool) -> Void

    init(_ text: String, checked: Bool, onCheckedChange: @escaping (Bool) -> Void) {
        self.text = text
        self.checked = checked
        self.onCheckedChange = onCheckedChange
    }

    var body: some View {
        Button { onCheckedChange(!checked) } label: {
            HStack(alignment: .center, spacing: Spacing.md) {
                PearlCheckboxMark(checked: checked)
                Text(text)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Spacing.xxs)
            .frame(minHeight: Spacing.touchTarget)
            .contentShape(Rectangle())
            .focusRing(RoundedRectangle.pearl(PearlShapes.small))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(checked ? Text("a11y_switch_on") : Text("a11y_switch_off"))
    }
}

/// The hairline between list rows (`HorizontalDivider(color = outlineVariant)`).
struct PearlDivider: View {
    var body: some View {
        Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
    }
}

extension View {
    /// A confirmation before something that can't be undone from here, e.g. withdrawing every upload. Cancel is always
    /// offered (`ConfirmDialog`). `destructive` shows the confirm word in the error colour, where the loss is decided
    /// (#221). iOS draws it as a system alert.
    func confirmDialog(
        isPresented: Binding<Bool>,
        title: String,
        text: String,
        confirmLabel: String,
        destructive: Bool = false,
        onConfirm: @escaping () -> Void
    ) -> some View {
        alert(title, isPresented: isPresented) {
            Button(String(localized: "cancel"), role: .cancel) {}
            Button(confirmLabel, role: destructive ? .destructive : nil, action: onConfirm)
        } message: {
            Text(text)
        }
    }
}

/// A link that leaves the app: a web page opens in the browser, an e-mail link in the mail app. When nothing takes the
/// link (no mail account, no browser) the reason is shown in an alert, where Android shows a toast (`ExternalLink`).
struct ExternalLink: View {
    private let url: String
    private let label: String
    private let noBrowser: String
    private let alignToText: Bool
    @Environment(\.openURL) private var openURL
    @State private var failed = false

    init(url: String, label: String, noBrowser: String, alignToText: Bool = false) {
        self.url = url
        self.label = label
        self.noBrowser = noBrowser
        self.alignToText = alignToText
    }

    var body: some View {
        // Web pages get the leaving-the-app mark; an e-mail link opens the mail app, which the label already says.
        TextAction(label, alignToText: alignToText, external: !url.hasPrefix("mailto:")) {
            guard let target = URL(string: url) else {
                failed = true
                return
            }
            openURL(target) { accepted in
                if !accepted { failed = true }
            }
        }
        .alert(noBrowser, isPresented: $failed) {
            Button(String(localized: "action_close"), role: .cancel) {}
        }
    }
}
