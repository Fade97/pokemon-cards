// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

// The building blocks of the Collections home: ports of `CollectionComponents.kt` (ListRow, ValueSummary, LinkRow,
// LanguageChips, ViewSwitch, progressText), `BinderCoverViews.kt` (CoverThumb) and `WeeklyChangeViews.kt`
// (WeeklyChangeLine). Nested in `CollectionsHome`, so they never clash with the same components the other collection
// screens port.

extension CollectionsHome {
    /// Side padding of the collection screens: the shared Pearl gutter (ADR 0014).
    static let screenPadding = Spacing.gutter

    /// Width of the cover in a binder row (#172): a small card, about as tall as the row's two text lines.
    static let coverThumbWidth: CGFloat = 36

    /// A hairline between rows and sections (`HorizontalDivider` in `outlineVariant`).
    struct Hairline: View {
        var body: some View {
            Rectangle().fill(Pearl.outlineVariant).frame(height: 1).accessibilityHidden(true)
        }
    }

    // MARK: progressText

    /// `progressText`: a count over a total like "87/165", the count in `countColor`, the slash and total muted, tabular
    /// figures (ADR 0010 number hierarchy).
    static func progressText(_ owned: Int, _ total: Int, countColor: Color = Pearl.onSurface) -> Text {
        Text(verbatim: String(owned)).foregroundStyle(countColor)
            + Text(verbatim: "/\(total)").fontWeight(.medium).foregroundStyle(Pearl.onSurfaceVariant)
    }

    // MARK: ListRow

    /// One row of a Pearl list (collections, binders): optional `leading` content (a binder's cover, #172), a title
    /// that may wrap to two lines, a muted second line (at most `subtitleMaxLines`) or `subtitleLines` of facts, an
    /// optional `below` line (the weekly price change, #173), an optional `trailing` block and a chevron. The whole row
    /// is one button of at least 56 pt. `accessibilityText` replaces what VoiceOver reads from the texts.
    struct ListRow: View {
        let title: String
        var subtitle: String? = nil
        var subtitleMaxLines: Int? = nil
        var subtitleLines: [[String]]? = nil
        var clickLabel: String? = nil
        var accessibilityText: String? = nil
        var leading: AnyView? = nil
        var below: AnyView? = nil
        var trailing: AnyView? = nil
        let action: () -> Void

        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            // At the accessibility sizes the trailing block (count and bar) sits under the texts instead of beside them.
            let stacked = typeSize.isAccessibilitySize
            Button(action: action) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if let leading {
                            leading
                            Spacer().frame(width: Spacing.md)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title)
                                .pearlText(.titleMedium)
                                .foregroundStyle(Pearl.onSurface)
                                .lineLimit(stacked ? nil : 2)
                                .multilineTextAlignment(.leading)
                            if let subtitleLines {
                                JoinedText(groups: subtitleLines, style: .bodySmall, color: Pearl.onSurfaceVariant, groupLines: true)
                                    .padding(.top, Spacing.xxs)
                            } else if let subtitle {
                                Text(subtitle)
                                    .pearlText(.bodySmall)
                                    .foregroundStyle(Pearl.onSurfaceVariant)
                                    .lineLimit(subtitleMaxLines)
                                    .multilineTextAlignment(.leading)
                                    .padding(.top, Spacing.xxs)
                            }
                            below
                            if stacked, let trailing {
                                trailing
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, Spacing.sm)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Spacer().frame(width: Spacing.md)
                        if !stacked { trailing }
                        PearlIconView(.chevronRight, size: 20)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                            .padding(.leading, Spacing.xs)
                    }
                    .frame(minHeight: 56)
                    .padding(.horizontal, CollectionsHome.screenPadding)
                    .padding(.vertical, Spacing.md)
                    Hairline().padding(.horizontal, CollectionsHome.screenPadding)
                }
                .contentShape(Rectangle())
                .focusRing(RoundedRectangle.pearl(PearlShapes.small), gap: -2)
            }
            .buttonStyle(PearlPlainButtonStyle())
            .focusEffectDisabled()
            .modifier(SpokenRow(text: accessibilityText, hint: clickLabel))
        }
    }

    /// A row read as one button: its own label when given, else its texts combined; `hint` says what a tap does.
    struct SpokenRow: ViewModifier {
        let text: String?
        let hint: String?

        func body(content: Content) -> some View {
            if let text {
                content
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(text)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(hint ?? "")
            } else {
                content
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(hint ?? "")
            }
        }
    }

    // MARK: ValueSummary

    /// `ValueSummary`: what the cards are worth in the main market, with its source (`label`) above and the coverage
    /// and price date below (#161); without any price "No prices yet". With `onCaptionClick` the caption is a 48 pt
    /// link (to All cards).
    struct ValueSummary: View {
        let value: CollectionValue?
        let caption: String
        var label: String? = nil
        var priceDate: Instant? = nil
        var onCaptionClick: (() -> Void)? = nil

        var body: some View {
            let priced = (value?.amountMinor ?? 0) > 0
            VStack(alignment: .leading, spacing: 0) {
                // The market's name and the amount are one thing to VoiceOver: "Cardmarket trend, €152.50", not a bare amount.
                VStack(alignment: .leading, spacing: 0) {
                    if let label {
                        Text(label).pearlText(.bodySmall).foregroundStyle(Pearl.onSurfaceVariant)
                    }
                    Group {
                        if let value, priced {
                            Text(verbatim: Money.format(value.amountMinor, currency: value.currency))
                                .pearlText(.displayMedium)
                                .foregroundStyle(Pearl.onSurface)
                        } else {
                            Text(CollectionsHome.text("collections_no_prices"))
                                .pearlText(.headlineSmall)
                                .foregroundStyle(Pearl.onSurfaceVariant)
                        }
                    }
                    .padding(.top, Spacing.xs)
                }
                .accessibilityElement(children: .combine)
                let details = CollectionsHome.valueDetails(value: value, priceDate: priceDate)
                if !details.isEmpty {
                    // One line while it fits, else each part on its own line: never a lone "·" at a line end.
                    JoinedText(parts: details, style: .bodySmall, color: Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.xs)
                }
                if let onCaptionClick {
                    LinkRow(text: caption, action: onCaptionClick).padding(.top, Spacing.xs)
                } else {
                    Text(caption)
                        .pearlText(PearlTextStyle.bodySmall.withWeight(600))
                        .foregroundStyle(Pearl.onSurface)
                        .padding(.top, Spacing.xs)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// `LinkRow`: a sea-glass text link with a chevron, at least 48 pt high, for "All cards, 12 copies".
    struct LinkRow: View {
        let text: String
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: Spacing.xxs) {
                    Text(text).pearlText(.labelLarge)
                    PearlIconView(.chevronRight, size: 18)
                }
                .foregroundStyle(Pearl.primary)
                .frame(minHeight: Spacing.touchTarget)
                .contentShape(Rectangle())
                .focusRing(RoundedRectangle.pearl(PearlShapes.small))
            }
            .buttonStyle(PearlPlainButtonStyle())
            .focusEffectDisabled()
        }
    }

    // MARK: LanguageChips

    /// `LanguageChips`: "All" plus one chip per language code; an empty selection means all. Wraps at large font sizes.
    /// Nothing with fewer than two languages.
    struct LanguageChips: View {
        let languages: [String]
        let selected: Set<String>
        let onToggle: (String?) -> Void

        var body: some View {
            if languages.count >= 2 {
                FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
                    // "All" beside the codes; VoiceOver still hears the full words (#221).
                    ChoiceChip(
                        CollectionsHome.text("collections_all_languages_short"),
                        selected: selected.isEmpty,
                        accessibilityLabel: CollectionsHome.text("collections_all_languages")
                    ) { onToggle(nil) }
                    ForEach(languages, id: \.self) { code in
                        // The visible code first, then the language: "DE, German" (label in name, #250).
                        ChoiceChip(
                            code.uppercased(),
                            selected: selected.contains(code),
                            accessibilityLabel: CollectionsHome.text(
                                "collections_language_chip_description", code.uppercased(), SearchLabels.languageName(code)
                            )
                        ) { onToggle(code) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, CollectionsHome.screenPadding)
            }
        }
    }

    // MARK: ViewSwitch

    /// `ViewSwitch`: a switch between a few views of one screen (#164). Looks like Pearl's segmented buttons (selected:
    /// sea-glass outline and text on the selection tint, the rest a quiet outline), without animation, but is a group of
    /// tabs for VoiceOver. Each segment is at least 48 pt high; labels wrap at large text sizes and all segments then
    /// grow to the tallest.
    struct ViewSwitch: View {
        let labels: [String]
        let selectedIndex: Int
        let onSelect: (Int) -> Void

        var body: some View {
            // Neighbours share one outline (-1 pt spacing); the selected one draws on top.
            HStack(spacing: -1) {
                ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                    segment(index: index, label: label)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
        }

        private func shape(_ index: Int) -> UnevenRoundedRectangle {
            let radius = PearlShapes.medium
            let first = index == 0
            let last = index == labels.count - 1
            return UnevenRoundedRectangle(
                topLeadingRadius: first ? radius : 0,
                bottomLeadingRadius: first ? radius : 0,
                bottomTrailingRadius: last ? radius : 0,
                topTrailingRadius: last ? radius : 0,
                style: .circular
            )
        }

        private func segment(index: Int, label: String) -> some View {
            let selected = index == selectedIndex
            let shape = shape(index)
            return Button { onSelect(index) } label: {
                Text(label)
                    .pearlText(.labelLarge)
                    .foregroundStyle(selected ? Pearl.primary : Pearl.onSurface)
                    .multilineTextAlignment(.center)
                    // Android breaks a long label at a syllable with a hyphen ("Wish-list"); SwiftUI has no
                    // hyphenation and broke "Wishlis-t" mid-word, so a one-word label shrinks to fit instead (200 %).
                    .lineLimit(label.contains(" ") ? nil : 1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .frame(maxWidth: .infinity, minHeight: Spacing.touchTarget, maxHeight: .infinity)
                    .background(selected ? Pearl.secondaryContainer : Color.clear, in: shape)
                    // A thicker outline marks the selected segment, not its colour alone (#250).
                    .overlay(shape.strokeBorder(selected ? Pearl.primary : Pearl.outline, lineWidth: selected ? 2 : 1))
                    .contentShape(shape)
                    .focusRing(shape)
            }
            .buttonStyle(PearlPlainButtonStyle())
            .focusEffectDisabled()
            .zIndex(selected ? 1 : 0)
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityHint(Text(verbatim: "\(index + 1) / \(labels.count)"))
        }
    }

    // MARK: CoverThumb

    /// `CoverThumb`: a binder's cover in its row (#172), the card's art, or the user's own photo where they prefer it
    /// (ADR 0009), with the numbered placeholder underneath. An empty binder (and the wishlist) shows a hollow card with
    /// the collections icon: hollow is Pearl's shape for "not owned" (ADR 0014). Decorative.
    struct CoverThumb: View {
        let cover: CopyWithCard?
        let photos: OwnPhotos
        var width: CGFloat = CollectionsHome.coverThumbWidth

        var body: some View {
            if let cover {
                CardImage(
                    source: photos.source(imageBase: cover.card.imageUrl, copies: [cover.copy.uuid], quality: .low),
                    localId: cover.card.localId,
                    printedTotal: cover.set.printedTotal
                )
                .frame(width: width)
            } else {
                let shape = RoundedRectangle.pearl(PearlShapes.small)
                shape
                    .strokeBorder(Pearl.missingSlotOutline, lineWidth: 1.5)
                    .frame(width: width, height: width / cardAspect)
                    .overlay {
                        PearlIconView(.navCollections, size: 18).foregroundStyle(Pearl.onSurfaceVariant)
                    }
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: WeeklyChangeLine

    /// The arrows of the weekly change (`ic_trend_up`, `ic_trend_down`, `ic_trend_flat`), drawn like Pearl icons.
    struct TrendIcon: Shape {
        let direction: PriceDirection

        private var data: [String] {
            switch direction {
            case .up: ["M12,19V5M6,11l6,-6 6,6"]
            case .down: ["M12,5V19M6,13l6,6 6,-6"]
            case .flat: ["M5,12H19M13,6l6,6 -6,6"]
            }
        }

        func path(in rect: CGRect) -> Path {
            var combined = Path()
            for item in data { combined.addPath(SVGPath.path(item)) }
            let scale = min(rect.width, rect.height) / 24
            return combined
                .applying(CGAffineTransform(scaleX: scale, y: scale))
                .strokedPath(StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round))
        }
    }

    /// `WeeklyChangeLine`: the weekly price change (#173) as one quiet line: an arrow, the signed amount and percentage;
    /// for free users (#186) the arrow and the direction in words only. Muted, never red or green. VoiceOver hears
    /// `weeklyChangeDescription` instead of "minus" and symbols.
    struct WeeklyChangeLine: View {
        let change: any WeeklyTrend
        var alignment: TextAlignment = .leading
        @ScaledMetric(relativeTo: .footnote) private var iconSize: CGFloat = 13

        var body: some View {
            HStack(alignment: .center, spacing: Spacing.xxs) {
                // The arrow grows with the text, so it stays readable at large font sizes.
                TrendIcon(direction: change.direction)
                    .fill(Pearl.onSurfaceVariant)
                    .frame(width: iconSize + 2, height: iconSize + 2)
                if alignment == .trailing {
                    // Hugs its words and wraps in a narrow value column (200 % text), right-aligned with the value;
                    // `JoinedText` would take the whole width and leave the arrow at the column's far edge.
                    Text(CollectionsHome.weeklyChangeParts(change).joined(separator: PartSeparator))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.trailing)
                } else {
                    JoinedText(
                        parts: CollectionsHome.weeklyChangeParts(change),
                        style: .bodySmall,
                        color: Pearl.onSurfaceVariant
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment == .trailing ? .trailing : .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CollectionsHome.weeklyChangeDescription(change))
        }
    }
}
