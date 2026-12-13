// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import UIKit

// Port of `ui/collections/RecapViews.kt` (#175): the recap row on the Collections home, the sheet to look at it before
// sharing, and the 9:16 image that is shared.

extension CollectionsHome {
    /// Completed sets named on the recap image; more become "+ 2 more".
    static let recapSets = 4

    /// The share image's own size (`ShareImageSize`): 360 × 640 pt, rendered at 3x to 1080 × 1920 px.
    static let shareImageSize = CGSize(width: 360, height: 640)

    /// `RecapRow`: a ready recap on the Collections home, "Your November in cards", with a dot until it was opened. It
    /// simply waits here; no notification asks for it.
    struct RecapRow: View {
        let entry: RecapEntry
        let action: () -> Void

        var body: some View {
            let shape = RoundedRectangle.pearl(PearlShapes.medium)
            Button(action: action) {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    if entry.new {
                        Circle().fill(Pearl.primary).frame(width: 8, height: 8).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(CollectionsHome.recapRowTitle(entry.period))
                            .pearlText(.titleSmall)
                            .foregroundStyle(Pearl.onSurface)
                        Text(CollectionsHome.text("recap_row_hint"))
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .background(Pearl.secondaryContainer, in: shape)
                .contentShape(shape)
                .focusRing(shape)
            }
            .buttonStyle(PearlPlainButtonStyle())
            .focusEffectDisabled()
            .accessibilityElement(children: .combine)
            .accessibilityHint(CollectionsHome.text("recap_open"))
            .padding(.horizontal, CollectionsHome.screenPadding)
            .padding(.vertical, Spacing.xs)
        }
    }

    /// `RecapSheet`: the recap to look at before sharing, the 9:16 image as it will be posted, Share and Close.
    struct RecapSheet: View {
        let recap: Recap
        let onDone: () -> Void
        @Environment(\.displayScale) private var displayScale

        var body: some View {
            ScrollView {
                VStack(spacing: Spacing.md) {
                    Text(CollectionsHome.text("recap_title", CollectionsHome.periodLabel(recap.period)))
                        .pearlText(.titleLarge)
                        .foregroundStyle(Pearl.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    RecapPreview(recap: recap)
                    Text(CollectionsHome.text("set_share_no_art"))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                    if let image = CollectionsHome.renderRecap(recap) {
                        ShareLink(
                            item: Image(uiImage: image),
                            subject: Text(CollectionsHome.text("recap_share_title")),
                            preview: SharePreview(
                                "foilark-recap-\(recap.period.key)",
                                image: Image(uiImage: image)
                            )
                        ) {
                            Text(CollectionsHome.text("set_share_image"))
                                .pearlText(.labelLarge)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PearlFilledButtonStyle(fillWidth: true))
                    }
                    TextAction(CollectionsHome.text("receipt_close"), action: onDone)
                }
                .padding(.horizontal, Spacing.gutter)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.xl)
            }
            .background(Pearl.surfaceContainerLow.ignoresSafeArea())
        }
    }

    /// The image as it will be posted, scaled down to the available width with a rounded frame. VoiceOver reads the
    /// recap's main facts instead of the picture.
    struct RecapPreview: View {
        let recap: Recap

        var body: some View {
            let size = CollectionsHome.shareImageSize
            GeometryReader { proxy in
                let scale = min(1, proxy.size.width / size.width)
                RecapImage(recap: recap)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
                    .clipShape(RoundedRectangle.pearl(PearlShapes.medium))
                    .overlay(RoundedRectangle.pearl(PearlShapes.medium).strokeBorder(Pearl.outlineVariant, lineWidth: 1))
                    .frame(maxWidth: .infinity)
            }
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxWidth: size.width)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CollectionsHome.recapDescription(recap))
            .accessibilityAddTraits(.isImage)
        }
    }

    /// The PNG that is shared: always Pearl light at the default text size, 1080 × 1920 px (`ShareCanvas`).
    @MainActor
    static func renderRecap(_ recap: Recap) -> UIImage? {
        let renderer = ImageRenderer(
            content: RecapImage(recap: recap)
                .frame(width: shareImageSize.width, height: shareImageSize.height)
                .environment(\.colorScheme, .light)
                .environment(\.dynamicTypeSize, .large)
        )
        renderer.scale = 3
        return renderer.uiImage
    }

    /// `RecapImage` (#175): the period, cards added and what they are worth now, the top find, completed sets and, with
    /// Pro, how the collection's value moved and its best riser. Numbers and names only (ADR 0009).
    struct RecapImage: View {
        let recap: Recap

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack(alignment: .center) {
                    LumifoilWordmark()
                    Spacer()
                    Text(CollectionsHome.periodLabel(recap.period))
                        .pearlText(.labelLarge)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                }
                Spacer().frame(height: Spacing.md)
                Text(CollectionsHome.text(recap.period.kind == .month ? "recap_overline_month" : "recap_overline_year"))
                    .pearlText(.labelLarge)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                Text(CollectionsHome.plural("recap_cards_added", recap.cardsAdded))
                    .pearlText(.displaySmall)
                    .foregroundStyle(Pearl.onSurface)
                let added = recap.valueAdded
                if added.pricedCopies > 0 {
                    Text(CollectionsHome.text("recap_worth_now", Money.format(added.amountMinor, currency: added.currency)))
                        .pearlText(.titleMedium)
                        .foregroundStyle(Pearl.onSurface)
                }
                if let change = recap.valueChange, change.startMinor > 0 {
                    Text(CollectionsHome.recapValueChange(change))
                        .pearlText(.bodyMedium)
                        .foregroundStyle(Pearl.onSurface)
                }
                CollectionsHome.Hairline().padding(.vertical, Spacing.xs)
                if let find = recap.topFind {
                    RecapBlock(label: CollectionsHome.text("recap_top_find")) {
                        CollectorNumber(localId: find.card.localId, printedTotal: find.set.printedTotal, style: .headlineSmall)
                        Text(find.card.name)
                            .pearlText(.titleMedium)
                            .foregroundStyle(Pearl.onSurface)
                            .lineLimit(1)
                        Text(verbatim: "\(find.set.name) · \(Money.format(find.quote.amountMinor, currency: find.quote.currency))")
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                if let riser = recap.bestRiser {
                    RecapBlock(label: CollectionsHome.text("recap_best_riser")) {
                        HStack(alignment: .center, spacing: Spacing.sm) {
                            CollectorNumber(localId: riser.card.localId, printedTotal: riser.set.printedTotal, style: .titleMedium)
                            Text(riser.card.name)
                                .pearlText(.bodyMedium)
                                .foregroundStyle(Pearl.onSurface)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: "+" + Money.format(riser.deltaMinor, currency: riser.currency))
                                .pearlText(.labelLarge)
                                .foregroundStyle(Pearl.primary)
                        }
                    }
                }
                if !recap.setsCompleted.isEmpty {
                    RecapBlock(label: CollectionsHome.plural("recap_sets_completed", recap.setsCompleted.count)) {
                        ForEach(Array(recap.setsCompleted.prefix(CollectionsHome.recapSets).enumerated()), id: \.offset) { _, set in
                            Text(verbatim: "\(set.name) (\(set.language.uppercased()))")
                                .pearlText(.bodyMedium)
                                .foregroundStyle(Pearl.onSurface)
                                .lineLimit(1)
                        }
                        let more = recap.setsCompleted.count - CollectionsHome.recapSets
                        if more > 0 {
                            Text(CollectionsHome.plural("receipt_more", more))
                                .pearlText(.bodySmall)
                                .foregroundStyle(Pearl.onSurfaceVariant)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 32)
            .frame(width: CollectionsHome.shareImageSize.width, height: CollectionsHome.shareImageSize.height, alignment: .topLeading)
            .background(Pearl.background)
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
        }
    }

    /// A labelled block of the recap image on the low raised surface.
    struct RecapBlock<Content: View>: View {
        let label: String
        @ViewBuilder let content: () -> Content

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(label).pearlText(.labelMedium).foregroundStyle(Pearl.onSurfaceVariant)
                content()
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Pearl.surfaceContainerLow, in: RoundedRectangle.pearl(PearlShapes.medium))
        }
    }
}
