// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The look of a Pearl chip: 32 pt high on the small (7 pt) corner, laid out in a 48 pt touch target.
struct PearlChipStyle: ButtonStyle {
    let fill: Color
    let border: Color
    let borderWidth: CGFloat
    let content: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle.pearl(PearlShapes.small)
        let text: Color = isEnabled ? content : Pearl.onSurface.opacity(0.38)
        configuration.label
            .foregroundStyle(text)
            .frame(minHeight: 32)
            .background(isEnabled ? fill : Color.clear, in: shape)
            .overlay(shape.strokeBorder(isEnabled ? border : Pearl.onSurface.opacity(0.12), lineWidth: borderWidth))
            .overlay(shape.fill(text.opacity(configuration.isPressed ? 0.12 : 0)))
            .focusRing(shape)
            .frame(minHeight: Spacing.touchTarget)
            .contentShape(Rectangle())
    }
}

/// Pearl's choice chip (ADR 0014), from `Chips.kt`: selected is a sea-glass outline on the selection tint with
/// sea-glass text, not selected is a quiet outline. No check mark, so a row of chips keeps its width. Used for language
/// filters and finish, edition and condition choices. A chip that opens a choice of its own is a `MenuChip`.
struct ChoiceChip: View {
    private let label: String
    private let selected: Bool
    private let enabled: Bool
    private let accessibilityText: String?
    private let action: () -> Void

    /// `accessibilityLabel` is what VoiceOver says instead of a short label ("All languages" for "All").
    init(_ label: String, selected: Bool, enabled: Bool = true, accessibilityLabel: String? = nil, action: @escaping () -> Void) {
        self.label = label
        self.selected = selected
        self.enabled = enabled
        self.accessibilityText = accessibilityLabel
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .pearlText(.labelLarge)
                .padding(.horizontal, Spacing.lg)
        }
        .buttonStyle(
            PearlChipStyle(
                fill: selected ? Pearl.secondaryContainer : Pearl.background,
                // The control role, not the divider one: at least 3:1 against the page in both themes (#221). Twice as
                // thick when selected, so the choice shows without telling colours apart (#250).
                border: selected ? Pearl.primary : Pearl.outline,
                borderWidth: selected ? 2 : 1,
                content: selected ? Pearl.primary : Pearl.onSurface
            )
        )
        .focusEffectDisabled()
        .disabled(!enabled)
        .accessibilityLabel(accessibilityText ?? label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A chip that opens a choice of its own, such as the language sheet on the set detail screen (#165). It looks like a
/// `ChoiceChip`, tinted while `active` (a choice narrows what is shown), but VoiceOver announces it as a button.
struct MenuChip: View {
    private let label: String
    private let active: Bool
    private let trailingIcon: PearlIcon
    private let action: () -> Void

    init(_ label: String, active: Bool, trailingIcon: PearlIcon = .expandMore, action: @escaping () -> Void) {
        self.label = label
        self.active = active
        self.trailingIcon = trailingIcon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                Text(label).pearlText(.labelLarge)
                PearlIconView(trailingIcon, size: 18)
                    .foregroundStyle(active ? Pearl.primary : Pearl.onSurfaceVariant)
            }
            .padding(.leading, Spacing.lg)
            .padding(.trailing, Spacing.sm)
        }
        .buttonStyle(
            PearlChipStyle(
                fill: active ? Pearl.secondaryContainer : Pearl.background,
                border: active ? Pearl.primary : Pearl.outline,
                borderWidth: active ? 2 : 1,
                content: active ? Pearl.primary : Pearl.onSurface
            )
        )
        .focusEffectDisabled()
        .accessibilityAddTraits(.isButton)
    }
}
