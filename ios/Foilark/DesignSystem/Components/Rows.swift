// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// A section heading with an optional quiet note at the end, e.g. "Recently added · Today", or an action there (a
/// `TextAction`); its 48 pt touch height then stands in for part of the padding. `dense` uses that tighter padding
/// without an action, for a heading that sits right on its own explanation. `first` is the first heading on a screen,
/// 8 pt under the bar (#221); `snug` is a heading right under a notice that already sets it apart: no padding above (#250).
struct SectionHeader<Action: View>: View {
    private let title: String
    private let trailing: String?
    private let dense: Bool
    private let first: Bool
    private let snug: Bool
    private let hasAction: Bool
    private let action: Action

    init(
        _ title: String,
        trailing: String? = nil,
        dense: Bool = false,
        first: Bool = false,
        snug: Bool = false,
        @ViewBuilder action: () -> Action
    ) {
        self.title = title
        self.trailing = trailing
        self.dense = dense
        self.first = first
        self.snug = snug
        self.hasAction = true
        self.action = action()
    }

    var body: some View {
        let tight = dense || hasAction
        let top: CGFloat = snug ? 0 : first ? Spacing.sm : tight ? Spacing.md : Spacing.xl
        let bottom: CGFloat = tight ? Spacing.xs : Spacing.md
        HStack(spacing: Spacing.md) {
            Text(title)
                .pearlText(.titleMedium)
                .foregroundStyle(Pearl.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let trailing {
                Text(trailing)
                    .pearlText(.labelSmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
            action
        }
        .frame(maxWidth: .infinity)
        .padding(.top, top)
        .padding(.bottom, bottom)
    }
}

extension SectionHeader where Action == EmptyView {
    init(_ title: String, trailing: String? = nil, dense: Bool = false, first: Bool = false, snug: Bool = false) {
        self.title = title
        self.trailing = trailing
        self.dense = dense
        self.first = first
        self.snug = snug
        self.hasAction = false
        self.action = EmptyView()
    }
}

/// A label and its value on one line with a divider below, e.g. "Cardmarket trend · 112,40 €". Values use proportional
/// figures: Schibsted's tabular set also widens `.` and `,`, which breaks up prices. A long value wraps instead of being
/// cut when the text is large. The label may have facts joined with " · " (`JoinedText`).
struct DataRow: View {
    private let label: [String]
    private let value: String

    init(label: [String], value: String) {
        self.label = label
        self.value = value
    }

    init(label: String, value: String) {
        self.init(label: [label], value: value)
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility sizes the value goes under its label: side by side, both wrap to many lines and the
        // label ran over the divider.
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(spacing: Spacing.lg))
        VStack(spacing: 0) {
            layout {
                JoinedText(parts: label, style: .bodyMedium, color: Pearl.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                Text(value)
                    .pearlText(.labelLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: stacked ? .infinity : nil, alignment: .leading)
            }
            .frame(minHeight: Spacing.touchTarget)
            .padding(.vertical, Spacing.md)
            Rectangle()
                .fill(Pearl.outlineVariant)
                .frame(height: 1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// A thin completion bar for a set, e.g. 87 of 165. The surrounding text says the numbers; this repeats them for
/// VoiceOver. `marks` are milestones (#169) as small gaps in the bar, so 25, 50 and 75 % read as steps (fractions 0…1).
struct CompletionBar: View {
    private let owned: Int
    private let total: Int
    private let marks: [CGFloat]
    private let trackColor: Color?

    /// `trackColor` is the rest of the set: a visible tone on the page and on raised covers alike, not the divider one
    /// (#221); the default is the outline role at 40 %.
    init(owned: Int, total: Int, marks: [CGFloat] = [], trackColor: Color? = nil) {
        self.owned = owned
        self.total = total
        self.marks = marks
        self.trackColor = trackColor
    }

    private var fraction: CGFloat {
        total > 0 ? min(max(CGFloat(owned) / CGFloat(total), 0), 1) : 0
    }

    var body: some View {
        let fraction = self.fraction
        let track = trackColor ?? Pearl.outline.opacity(0.40)
        Canvas { context, size in
            let radius = size.height / 2
            let full = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius, style: .circular)
            context.fill(full, with: .color(track))
            // At least a dot of fill once anything is owned: 1 of 191 on a short bar was under a pixel and read as none.
            if fraction > 0 {
                let width = max(size.width * fraction, size.height)
                let bar = Path(roundedRect: CGRect(x: 0, y: 0, width: width, height: size.height), cornerRadius: radius, style: .circular)
                context.fill(bar, with: .color(Pearl.primary))
            }
            // Milestones as small gaps in the bar.
            let gapWidth: CGFloat = 2
            for mark in marks {
                let gap = CGRect(x: size.width * mark - gapWidth / 2, y: 0, width: gapWidth, height: size.height)
                context.fill(Path(gap), with: .color(Pearl.background))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 3)
        // The value in percent on an element of touch height (review d5b): the 3 pt bar itself was an element too
        // small to find by touch, and the accessibility audit flagged its hit area. The overlay grows past the bar
        // without moving anything around it.
        .accessibilityHidden(true)
        .overlay {
            Color.clear
                .frame(height: Spacing.touchTarget)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityValue(Text(Double(fraction), format: .percent.precision(.fractionLength(0))))
        }
    }
}

/// A small count that asks for attention, e.g. scans waiting for review (#98). Amber, so it never reads as a selected
/// state. Hidden at zero. Put the spoken meaning on the control it sits on.
struct CountBadge: View {
    private let count: Int

    init(_ count: Int) {
        self.count = count
    }

    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : String(count))
                .pearlText(.labelSmall)
                .foregroundStyle(Pearl.onTertiaryContainer)
                .padding(.horizontal, Spacing.xs)
                .frame(minWidth: 16, minHeight: 16)
                .background(Pearl.tertiaryContainer, in: Capsule())
                .accessibilityHidden(true)
        }
    }
}
