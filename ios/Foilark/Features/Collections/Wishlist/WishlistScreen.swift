// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The wishlist (#134): wanted prints, which are not copies, so they count nowhere else. Still wanted ones come first; a
/// print the user owns a copy of now says so and stays until removed. Tapping a row opens the card. Port of
/// `WishlistScreen` in `ui/collections/WishlistScreen.kt`.
struct WishlistScreen: View {
    let model: WishlistViewModel
    var onBack: () -> Void = {}
    var onOpenCard: (_ cardId: String, _ language: String) -> Void = { _, _ in }
    /// Opens Search, the one way to add a card to an empty list (#174).
    var onFindCard: () -> Void = {}
    /// Lays the list out at full height without a scroll view, for `ImageRenderer` (it cannot draw lazy stacks).
    var scrollable = true

    var body: some View {
        DetailScaffold(title: PriceLabels.string("wishlist_title"), onBack: onBack) {
            if let list = model.entries {
                if scrollable {
                    PearlScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) { items(list) }
                            .collectionColumn()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) { items(list) }
                        .collectionColumn()
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                Color.clear
            }
        }
    }

    @ViewBuilder
    private func items(_ list: [WantedWithCard]) -> some View {
        WishlistParts.Intro(empty: list.isEmpty, onFindCard: onFindCard)
        ForEach(list, id: \.wanted.id) { entry in
            WishlistParts.WantedRow(
                entry: entry,
                onClick: { onOpenCard(entry.card.id, entry.card.language) },
                onRemove: { model.remove(entry) }
            )
        }
    }
}

/// The wishlist's pieces, in a namespace of their own like the collection detail's.
enum WishlistParts {
    /// What wanted cards are above the wanted rows; while there are none, how to add one and the one way there (#174):
    /// `onFindCard` opens Search. Port of `WishlistIntro`.
    struct Intro: View {
        let empty: Bool
        let onFindCard: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                PlaceholderText(PriceLabels.string(empty ? "wishlist_empty" : "wishlist_hint"))
                    .padding(.vertical, Spacing.md)
                if empty {
                    SecondaryButton(PriceLabels.string("wishlist_find"), action: onFindCard)
                        .padding(.bottom, Spacing.md)
                } else {
                    Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.gutter)
        }
    }

    /// One wanted print: the collector number, the name, set and language, and Remove. On a narrow row (#121) the number
    /// goes above the name, as in `CopyRow`. Port of `WantedRow`.
    struct WantedRow: View {
        let entry: WantedWithCard
        let onClick: () -> Void
        let onRemove: () -> Void

        @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
        @State private var measuredWidth: CGFloat?

        var body: some View {
            let stacked = CardDetailRules.isNarrowRow(width: measuredWidth ?? 393, textScale: textScale)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button(action: onClick) {
                        HStack(spacing: 0) {
                            if !stacked { number.padding(.trailing, Spacing.md) }
                            VStack(alignment: .leading, spacing: 0) {
                                if stacked { number }
                                Text(entry.card.name)
                                    .pearlText(.titleSmall)
                                    .foregroundStyle(Pearl.onSurface)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text(CollectionDetail.Labels.wantedDetails(entry))
                                    .pearlText(.bodySmall)
                                    .foregroundStyle(Pearl.onSurfaceVariant)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                        // In the label: outside the button its focus is not visible to the ring.
                        .focusRing(RoundedRectangle.pearl(PearlShapes.small), gap: -2)
                    }
                    .buttonStyle(PearlPlainButtonStyle())
                    .focusEffectDisabled()
                    .accessibilityHint(PriceLabels.string("collections_open_card"))
                    TextAction(
                        PriceLabels.string("wishlist_remove_short"),
                        accessibilityLabel: CollectionDetail.Labels.wantedRemoveDescription(entry),
                        action: onRemove
                    )
                }
                .padding(.vertical, Spacing.sm)
                Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
            }
            .padding(.horizontal, Spacing.gutter)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
        }

        private var number: some View {
            CollectorNumber(localId: entry.card.localId, printedTotal: entry.set.printedTotal, style: .titleMedium)
        }
    }
}
