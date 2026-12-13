// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

// The Scan screen's sheets: where scans go (#139), the latest copy's variant, the session receipt (#163). Ports of
// `ScanTargetSheet`, `VariantSheet` (with Review's `VariantChoices`) and `SessionReceiptViews.kt`.

/// Where scans go besides All Cards: All cards only, or one custom collection. The choice is kept (also after a
/// restart) until the user changes it or deletes that collection.
struct ScanTargetSheet: View {
    let collections: [CollectionSummary]
    let chosenId: Int64?
    let onChoose: (Int64?) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(ScanLabels.string("scan_target_title"))
                    .pearlText(.titleLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .accessibilityAddTraits(.isHeader)
                Text(ScanLabels.string(collections.isEmpty ? "scan_target_none" : "scan_target_hint"))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                FlowLayout(spacing: Spacing.sm) {
                    ChoiceChip(ScanLabels.string("collections_only_all_cards"), selected: chosenId == nil) { onChoose(nil) }
                    ForEach(collections, id: \.id) { collection in
                        ChoiceChip(collection.name, selected: collection.id == chosenId) { onChoose(collection.id) }
                    }
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Pearl.surfaceContainerLow)
    }
}

/// Finish, edition and condition chips with their state: "default" before the user picks one, "your choice" after
/// (Review's `VariantChoices`, shared on Android with this sheet).
struct ScanVariantChoices: View {
    let finishes: [Finish]
    let variant: CopyVariant
    let onChoose: (CopyVariant) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            group("variant_finish", values: finishes, selected: variant.finish, chosen: variant.finishChosen,
                  label: ScanLabels.finishKey) { onChoose(variant.withFinish($0)) }
            group("variant_edition", values: Edition.allCases, selected: variant.edition, chosen: variant.editionChosen,
                  label: ScanLabels.editionKey) { onChoose(variant.withEdition($0)) }
            group("variant_condition", values: Condition.allCases, selected: variant.condition, chosen: variant.conditionChosen,
                  label: ScanLabels.conditionKey) { onChoose(variant.withCondition($0)) }
        }
    }

    @ViewBuilder
    private func group<T: Hashable>(
        _ titleKey: String, values: [T], selected: T, chosen: Bool, label: @escaping (T) -> String,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 0) {
            Text(ScanLabels.string(titleKey))
                .pearlText(.titleSmall)
                .foregroundStyle(Pearl.onSurface)
            Text(ScanLabels.string("variant_state_separator") + ScanLabels.string(chosen ? "variant_state_chosen" : "variant_state_default"))
                .pearlText(.labelMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
        }
        .padding(.top, Spacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        FlowLayout(spacing: Spacing.sm) {
            ForEach(values, id: \.self) { value in
                ChoiceChip(ScanLabels.string(label(value)), selected: value == selected) { onSelect(value) }
            }
        }
    }
}

/// Finish, edition and condition of the latest added copy, as the user's choice. Saved at once.
struct ScanVariantSheet: View {
    let added: LastScan.Added
    let onChoose: (CopyVariant) -> Void
    let onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(ScanLabels.cardTitle(added.card))
                    .pearlText(.titleLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .accessibilityAddTraits(.isHeader)
                Text(ScanLabels.string("variant_not_detected"))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                ScanVariantChoices(
                    finishes: finishOrder(Printings.ofKeys(added.card.printings ?? [])),
                    variant: added.variant,
                    onChoose: onChoose
                )
                PrimaryButton(ScanLabels.string("scan_variant_done"), fillWidth: true, action: onDone)
                    .padding(.top, Spacing.md)
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Pearl.surfaceContainerLow)
    }
}

/// Prints listed by name; the rest are summed up as "+ 12 more".
private let receiptLines = 6

/// The session receipt to look at before sharing (#163): the image as it will be posted, scaled to the screen, and
/// Share, which renders exactly that image and opens the share sheet. Nothing is uploaded.
struct ScanReceiptSheet: View {
    let model: ScanViewModel
    let onDone: () -> Void
    @State private var image: Image?

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.md) {
                Text(ScanLabels.string("receipt_title"))
                    .pearlText(.titleLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                if let receipt = model.receipt {
                    if receipt.isEmpty {
                        Text(ScanLabels.string("receipt_empty"))
                            .pearlText(.bodyMedium)
                            .foregroundStyle(Pearl.onSurface)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ScanReceiptImage(receipt: receipt, today: .now)
                            .frame(width: ScanReceiptImage.size.width, height: ScanReceiptImage.size.height)
                            .scaleEffect(0.8)
                            .frame(width: ScanReceiptImage.size.width * 0.8, height: ScanReceiptImage.size.height * 0.8)
                            .clipShape(RoundedRectangle.pearl(PearlShapes.large))
                            .overlay(RoundedRectangle.pearl(PearlShapes.large).strokeBorder(Pearl.outlineVariant, lineWidth: 1))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(ScanReceiptImage.description(receipt))
                        Text(ScanLabels.string("receipt_no_art"))
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                        if let image {
                            ShareLink(
                                item: image,
                                subject: Text(ScanLabels.string("receipt_share_title")),
                                preview: SharePreview(ScanLabels.string("receipt_title"), image: image)
                            ) {
                                Text(ScanLabels.string("receipt_share")).pearlText(.labelLarge)
                            }
                            .buttonStyle(PearlFilledButtonStyle(fillWidth: true))
                        }
                    }
                }
                TextAction(ScanLabels.string("receipt_close"), action: onDone)
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.xl)
        }
        .background(Pearl.surfaceContainerLow)
        .task { await model.observeReceipt() }
        .task(id: model.receipt) { image = model.receipt.flatMap { ScanReceiptImage.render($0) } }
    }
}

/// The image itself: always Pearl light and at the default text size, so every receipt looks the same whatever the
/// phone's theme and text size. No card art (ADR 0009): numbers, names and prices; a small foilark wordmark, nothing
/// else branded. The market, currency, price date and unpriced copies are always on it.
struct ScanReceiptImage: View {
    /// 9:16, as Android's `ShareCanvas`.
    static let size = CGSize(width: 360, height: 640)

    let receipt: SessionReceipt
    let today: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                LumifoilWordmark()
                Spacer()
                Text(ScanLabels.formatDate(Instant(today)))
                    .pearlText(.labelLarge)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
            Spacer().frame(height: Spacing.md)
            Text(ScanLabels.string("receipt_heading"))
                .pearlText(.labelLarge)
                .foregroundStyle(Pearl.onSurfaceVariant)
            Text(ScanLabels.plural("receipt_cards", receipt.cards))
                .pearlText(.displaySmall)
                .foregroundStyle(Pearl.onSurface)
            value
            Text(Self.stats(receipt))
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurface)
            if let best = receipt.bestFind { bestFind(best) }
            Rectangle().fill(Pearl.outlineVariant).frame(height: 1).padding(.vertical, Spacing.xs)
            ForEach(Array(receipt.lines.prefix(receiptLines).enumerated()), id: \.offset) { _, line in row(line) }
            let more = receipt.lines.count - receiptLines
            if more > 0 {
                Text(ScanLabels.plural("receipt_more", more))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 32)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Pearl.background)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    @ViewBuilder
    private var value: some View {
        let value = receipt.value
        if value.pricedCopies == 0 {
            Text(ScanLabels.string("receipt_no_prices"))
                .pearlText(.titleMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
        } else {
            Text(Money.format(value.amountMinor, currency: value.currency, locale: UiLocale.current))
                .pearlText(.headlineMedium)
                .foregroundStyle(Pearl.onSurface)
            Text(Self.valueDetails(receipt))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
        }
    }

    private func bestFind(_ line: ReceiptLine) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(ScanLabels.string("receipt_best_find"))
                .pearlText(.labelMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
            CollectorNumber(localId: line.card.localId, printedTotal: line.set.printedTotal, style: .headlineSmall)
            Text(line.card.name)
                .pearlText(.titleMedium)
                .foregroundStyle(Pearl.onSurface)
                .lineLimit(1)
            Text(([line.set.name] + [line.quote.map { Money.format($0.amountMinor, currency: $0.currency, locale: UiLocale.current) }]
                    .compactMap { $0 }).joined(separator: " · "))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .lineLimit(1)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pearl.surfaceContainerLow, in: RoundedRectangle.pearl(PearlShapes.medium))
        .padding(.top, Spacing.xs)
    }

    /// "025/165  Pikachu ×2   €8.40", like a till receipt.
    private func row(_ line: ReceiptLine) -> some View {
        HStack(spacing: Spacing.sm) {
            CollectorNumber(localId: line.card.localId, printedTotal: line.set.printedTotal, style: .labelLarge)
            Text(line.copies > 1 ? ScanLabels.string("receipt_line_copies", line.card.name, line.copies) : line.card.name)
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurface)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(line.quote.map { Money.format($0.amountMinor * Int64(line.copies), currency: $0.currency, locale: UiLocale.current) }
                 ?? ScanLabels.string("receipt_no_price"))
                .pearlText(.labelLarge)
                .foregroundStyle(line.quote != nil ? Pearl.onSurface : Pearl.onSurfaceVariant)
        }
    }

    /// "Cardmarket trend, all languages · Oldest price from Nov 17, 2026 · 2 without a EUR price".
    static func valueDetails(_ receipt: SessionReceipt) -> String {
        let value = receipt.value
        var parts = [ScanLabels.marketLabel(value.source)]
        if let date = receipt.priceDate {
            parts.append(ScanLabels.string(value.pricedCopies > 1 ? "price_oldest_as_of" : "price_as_of", ScanLabels.formatDate(date)))
        }
        if value.unpricedCopies > 0 {
            parts.append(ScanLabels.plural("scan_session_unpriced", value.unpricedCopies, value.currency))
        }
        return parts.joined(separator: " · ")
    }

    /// "6 new set slots · 3 sets", or just "1 set" when every card filled a slot already owned.
    static func stats(_ receipt: SessionReceipt) -> String {
        var parts: [String] = []
        if receipt.newSlots > 0 { parts.append(ScanLabels.plural("receipt_new_slots", receipt.newSlots)) }
        parts.append(ScanLabels.plural("receipt_sets", receipt.sets))
        return parts.joined(separator: " · ")
    }

    /// What VoiceOver reads for the image: the same facts in one sentence.
    static func description(_ receipt: SessionReceipt) -> String {
        let value = receipt.value.pricedCopies > 0
            ? Money.format(receipt.value.amountMinor, currency: receipt.value.currency, locale: UiLocale.current)
            : nil
        return ([ScanLabels.plural("receipt_cards", receipt.cards), value, stats(receipt)].compactMap { $0 }).joined(separator: ", ")
    }

    /// The image to share, rendered at 3× (Android renders the canvas at its pixel size).
    @MainActor
    static func render(_ receipt: SessionReceipt) -> Image? {
        let renderer = ImageRenderer(content: ScanReceiptImage(receipt: receipt, today: .now))
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}
