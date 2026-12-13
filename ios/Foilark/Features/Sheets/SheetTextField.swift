// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UIKit

/// Material's `OutlinedTextField` as the sheets use it: 56 pt high on the medium corner, the label inside while the
/// field is empty and unfocused and on the border otherwise, a 1 pt outline that turns 2 pt sea-glass with the keyboard
/// (red with `error`), an optional suffix (the currency) and supporting text under it. With `minLines` above one it
/// grows with its text, as the description field does.
struct SheetTextField: View {
    private let label: String
    private let placeholder: String?
    @Binding private var text: String
    private let suffix: String?
    private let error: Bool
    private let supportingText: String?
    private let keyboard: UIKeyboardType
    private let capitalization: TextInputAutocapitalization
    private let minLines: Int
    private let backdrop: Color

    /// The field's height and the label's place follow the text size, so a large label never covers the value.
    @ScaledMetric(relativeTo: .body) private var fieldHeight: CGFloat = 56
    @ScaledMetric(relativeTo: .caption) private var floatedLift: CGFloat = 9
    @ScaledMetric(relativeTo: .body) private var restingDrop: CGFloat = 16
    @FocusState private var focused: Bool
    @Environment(\.sheetSnapshot) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        _ label: String,
        text: Binding<String>,
        placeholder: String? = nil,
        suffix: String? = nil,
        error: Bool = false,
        supportingText: String? = nil,
        keyboard: UIKeyboardType = .default,
        capitalization: TextInputAutocapitalization = .never,
        minLines: Int = 1,
        backdrop: Color = Pearl.surfaceContainerLow
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.suffix = suffix
        self.error = error
        self.supportingText = supportingText
        self.keyboard = keyboard
        self.capitalization = capitalization
        self.minLines = minLines
        self.backdrop = backdrop
    }

    private var floated: Bool { focused || !text.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            field
            if let supportingText {
                Text(supportingText)
                    .pearlText(.bodySmall)
                    .foregroundStyle(error ? Pearl.error : Pearl.onSurfaceVariant)
                    .padding(.horizontal, Spacing.lg)
            }
        }
    }

    private var field: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let accent: Color = error ? Pearl.error : (focused ? Pearl.primary : Pearl.onSurfaceVariant)
        let border: Color = error ? Pearl.error : (focused ? Pearl.primary : Pearl.outline)
        return HStack(alignment: minLines > 1 ? .top : .center, spacing: Spacing.sm) {
            input
            if let suffix {
                Text(suffix)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.top, floated ? floatedLift : 0)
        .padding(.vertical, minLines > 1 ? Spacing.md : 0)
        .frame(minHeight: fieldHeight, alignment: minLines > 1 ? .topLeading : .center)
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .overlay(shape.strokeBorder(border, lineWidth: focused || error ? 2 : 1))
        .overlay(alignment: .topLeading) {
            Text(label)
                .pearlText(floated ? .bodySmall : .bodyLarge)
                .foregroundStyle(accent)
                .lineLimit(1)
                .padding(.horizontal, floated ? Spacing.xs : 0)
                .background(floated ? backdrop : Color.clear)
                // Floated: centred on the top border, 12 pt in. Resting: where the typed text starts.
                .offset(x: floated ? Spacing.md : Spacing.lg, y: floated ? -floatedLift : (minLines > 1 ? Spacing.md : restingDrop))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(reduceMotion ? nil : PearlMotion.quick, value: floated)
        }
    }

    @ViewBuilder
    private var input: some View {
        if snapshot {
            Text(text.isEmpty && focused ? (placeholder ?? "") : text)
                .pearlText(.bodyLarge)
                .foregroundStyle(Pearl.onSurface)
                .lineLimit(minLines > 1 ? nil : 1)
                .frame(maxWidth: .infinity, minHeight: minLines > 1 ? lineHeight(minLines) : nil, alignment: .leading)
        } else {
            TextField("", text: $text, prompt: promptText, axis: minLines > 1 ? .vertical : .horizontal)
                .pearlText(.bodyLarge)
                .foregroundStyle(Pearl.onSurface)
                .tint(Pearl.primary)
                .focused($focused)
                .textFieldStyle(.plain)
                .keyboardType(keyboard)
                .textInputAutocapitalization(capitalization)
                .lineLimit(minLines > 1 ? minLines...(minLines + 4) : 1...1)
                .accessibilityLabel(label)
        }
    }

    /// The placeholder shows only while the field has the keyboard, once the label has moved out of the way.
    private var promptText: Text? {
        guard let placeholder, focused else { return nil }
        return Text(placeholder).foregroundStyle(Pearl.onSurfaceVariant)
    }

    private func lineHeight(_ lines: Int) -> CGFloat { CGFloat(lines) * 24 }
}
