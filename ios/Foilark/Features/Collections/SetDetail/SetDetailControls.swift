// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

// The control row above the grid and the language sheet of `SetDetailScreen.kt` (`FilterRow`, `LanguageSheet`,
// `LanguageChips`), with the three icons the Pearl set has no case for yet (`ic_view_cards`, `ic_view_compact`,
// `ic_info`).

/// Pearl outline icons of the set screen: same geometry as the Android vector drawables, 24 pt grid, 1.7 stroke.
enum SetDetailGlyph {
    case viewCards, viewCompact, info

    var pathData: [String] {
        switch self {
        case .viewCards:
            ["M3.5,5.5h7v13h-7Z", "M13.5,5.5h7v13h-7Z"]
        case .viewCompact:
            ["M4.5,4.5h5.5v5.5h-5.5Z", "M14,4.5h5.5v5.5h-5.5Z", "M4.5,14h5.5v5.5h-5.5Z", "M14,14h5.5v5.5h-5.5Z"]
        case .info:
            ["M21,12A9,9 0,1 1,3,12A9,9 0,1 1,21,12Z", "M12,11v5.5", "M12,7.75v0.01"]
        }
    }
}

private struct SetDetailGlyphShape: Shape {
    let glyph: SetDetailGlyph

    func path(in rect: CGRect) -> Path {
        var combined = Path()
        for data in glyph.pathData { combined.addPath(SVGPath.path(data)) }
        let scale = min(rect.width, rect.height) / 24
        return combined
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .strokedPath(StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round))
    }
}

struct SetDetailGlyphView: View {
    let glyph: SetDetailGlyph
    var size: CGFloat = 24

    var body: some View {
        SetDetailGlyphShape(glyph: glyph)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Lays its views out in lines like Compose's `FlowRow`, and lets the last one take what is left of its line, so the
/// view toggle and the info button end whichever line they land on: the filters' line when they fit, else the language
/// chip's (`Modifier.weight(1f)` in a `FlowRow`).
struct SetDetailFilterLayout: Layout {
    var spacing: CGFloat = Spacing.sm

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(maxWidth: bounds.width, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for index in sizes.indices where sizes[index].width > maxWidth {
            sizes[index] = subviews[index].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
        var lines: [[Int]] = [[]]
        var lineWidth: CGFloat = 0
        for index in sizes.indices {
            let needed = lines[lines.count - 1].isEmpty ? sizes[index].width : lineWidth + spacing + sizes[index].width
            if needed > maxWidth, !lines[lines.count - 1].isEmpty {
                lines.append([index])
                lineWidth = sizes[index].width
            } else {
                lines[lines.count - 1].append(index)
                lineWidth = needed
            }
        }

        var frames = [CGRect](repeating: .zero, count: subviews.count)
        var y: CGFloat = 0
        var widest: CGFloat = 0
        for line in lines where !line.isEmpty {
            var x: CGFloat = 0
            var lineSizes = line.map { sizes[$0] }
            if let last = line.last, last == subviews.count - 1, maxWidth.isFinite {
                let used = line.dropLast().reduce(CGFloat(0)) { $0 + sizes[$1].width + spacing }
                let width = max(sizes[last].width, maxWidth - used)
                let measured = subviews[last].sizeThatFits(ProposedViewSize(width: width, height: nil))
                lineSizes[lineSizes.count - 1] = CGSize(width: width, height: measured.height)
            }
            let height = lineSizes.map(\.height).max() ?? 0
            for (position, index) in line.enumerated() {
                let size = lineSizes[position]
                frames[index] = CGRect(x: x, y: y + (height - size.height) / 2, width: size.width, height: size.height)
                x += size.width + spacing
            }
            widest = max(widest, x - spacing)
            y += height
        }
        return (frames, CGSize(width: widest, height: y))
    }
}

/// The control row above the grid (#165): All, Owned and Missing, the language chip for sets in two or more languages,
/// and at the end the view toggle and the legend's info button. Everything wraps rather than scrolls, so no chip is ever
/// cut off or hidden past the edge at a large text size (council review, #218); on a phone at 1x the filters and
/// buttons fit one line, the language chip may take a second. Missing counts every slot the Missing filter shows,
/// secret rares included, so it adds up with the header's 7/165 and "Secret rares 0/42" lines together (#161, #218).
struct SetDetailFilterRow: View {
    let state: SetDetailUiState
    let detail: SetDetail
    let onFilter: (SlotFilter) -> Void
    let onLanguages: () -> Void
    let onMode: (SetViewMode) -> Void
    let onToggleLegend: () -> Void

    /// An icon button's space around its 24 pt icon: (48 − 24) / 2.
    private static let iconInset: CGFloat = 12

    var body: some View {
        let compact = state.mode == .compact
        SetDetailFilterLayout(spacing: Spacing.sm) {
            // All, Owned and Missing all count slots, so the three add up (200 + 7 = 207, #218).
            ChoiceChip(
                SetDetailLabels.format("collections_filter_all_count", detail.slots.count),
                selected: state.filter == .all
            ) { onFilter(.all) }
            ChoiceChip(
                SetDetailLabels.format("collections_filter_owned", detail.ownedNumbers),
                selected: state.filter == .owned
            ) { onFilter(.owned) }
            ChoiceChip(
                SetDetailLabels.format("collections_filter_missing", detail.missing.total),
                selected: state.filter == .missing
            ) { onFilter(.missing) }
            if detail.languages.count >= 2 {
                let label = languageChipLabel(languages: detail.languages, selected: state.selectedLanguages)
                    ?? String(localized: "collections_all_languages")
                // Tinted while a language is chosen, so a narrowed grid never passes for the whole set.
                MenuChip(label, active: !state.selectedLanguages.isEmpty, action: onLanguages)
                    .accessibilityLabel(SetDetailLabels.format("collections_languages_chip_description", label))
            }
            // Moved out by the icon buttons' inner padding, so the info icon ends on the screen's gutter like the value above.
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button { onMode(compact ? .cards : .compact) } label: {
                    SetDetailGlyphView(glyph: compact ? .viewCards : .viewCompact)
                }
                .buttonStyle(PearlIconButtonStyle(tint: Pearl.onSurfaceVariant))
                .focusEffectDisabled()
                .padding(.leading, Spacing.xs)
                .accessibilityLabel(
                    NSLocalizedString(compact ? "collections_view_show_cards" : "collections_view_show_compact", comment: "")
                )
                Button(action: onToggleLegend) {
                    SetDetailGlyphView(glyph: .info)
                }
                .buttonStyle(PearlIconButtonStyle(tint: state.legendShown ? Pearl.primary : Pearl.onSurfaceVariant))
                .focusEffectDisabled()
                // Pearl's selection tint behind the icon while the legend is open, as on a selected chip (ADR 0014).
                .background {
                    if state.legendShown { Circle().fill(Pearl.secondaryContainer) }
                }
                .accessibilityLabel(String(localized: "collections_legend_toggle"))
                .accessibilityAddTraits(state.legendShown ? .isSelected : [])
            }
            .offset(x: Self.iconInset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "All" plus one chip per language code; an empty selection means all. Wraps at large text sizes.
struct SetDetailLanguageChips: View {
    let languages: [String]
    let selected: Set<String>
    let onToggle: (String?) -> Void

    var body: some View {
        if languages.count >= 2 {
            FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
                // "All" beside the codes: "All languages" left JA alone on a second line at 1.3x text (#221); VoiceOver
                // still hears the full words.
                ChoiceChip(
                    String(localized: "collections_all_languages_short"),
                    selected: selected.isEmpty,
                    accessibilityLabel: String(localized: "collections_all_languages")
                ) { onToggle(nil) }
                ForEach(languages, id: \.self) { code in
                    // The visible code first, then the language: "DE, German", so voice control finds the chip by
                    // what it shows (#250) and VoiceOver still says the language.
                    ChoiceChip(
                        code.uppercased(),
                        selected: selected.contains(code),
                        accessibilityLabel: SetDetailLabels.format(
                            "collections_language_chip_description", code.uppercased(), SearchLabels.languageName(code)
                        )
                    ) { onToggle(code) }
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The set's languages behind the language chip (#165); a choice applies at once, as the chips did in the row.
struct SetDetailLanguageSheet: View {
    let languages: [String]
    let selected: Set<String>
    let onToggle: (String?) -> Void
    @State private var height: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: "collections_languages_title"))
                .pearlText(.headlineSmall)
                .foregroundStyle(Pearl.onSurface)
                .padding(.horizontal, Spacing.gutter)
                .accessibilityAddTraits(.isHeader)
            SetDetailLanguageChips(languages: languages, selected: selected, onToggle: onToggle)
                .padding(.top, Spacing.md)
        }
        .padding(.top, Spacing.xl)
        .padding(.bottom, Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            height = newHeight
        }
        .presentationDetents([.height(height)])
        .presentationBackground(Pearl.surfaceContainerLow)
        .presentationCornerRadius(PearlShapes.extraLarge)
        .presentationDragIndicator(.visible)
    }
}
