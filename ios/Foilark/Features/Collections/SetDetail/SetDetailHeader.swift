// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The 25, 50 and 75 % milestones (#169) as marks on the completion bar; 100 % is its end.
let setDetailMilestoneMarks: [CGFloat] = Milestones.levels.filter { $0 < 100 }.map { CGFloat($0) / 100 }

/// The set's count as the strongest type (ADR 0010), its series and languages above, the value with its source at the
/// end, and the completion bar. All from the same slots as the checklist: the count and bar cover the printed total,
/// owned secret rares beyond it show apart as "+N secret" or "Secret rares 12/42" (#132, #169). `SetHeader` in
/// `SetDetailScreen.kt`.
struct SetDetailHeader: View {
    let detail: SetDetail
    let selectedLanguages: Set<String>
    let value: CollectionValue?
    let priceDate: Instant?
    let source: PriceSource

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the accessibility sizes the value goes under the count: beside it, it wrapped to a few letters per line.
        let countAndValue = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        let progress = detail.progress
        let secretTotal = SetDetailLabels.secretTotal(detail)
        let series = detail.set.series.trimmingCharacters(in: .whitespacesAndNewlines)
        let languageLabel = SetDetailLabels.languageLabel(setLanguages: detail.languages, selected: selectedLanguages)
        VStack(alignment: .leading, spacing: 0) {
            JoinedText(
                parts: [series, languageLabel].filter { !$0.isEmpty },
                style: .bodySmall,
                color: Pearl.onSurfaceVariant
            )
            // The count with its secret-rare line on the left, the value at the top right: the count stays right under
            // the series line, however many lines the value takes (#218). The count side keeps its natural width (it
            // never breaks); the value takes the rest and wraps in it.
            countAndValue {
                VStack(alignment: .leading, spacing: 0) {
                    NumberOverTotal(
                        number: String(progress.base),
                        total: String(progress.printedTotal),
                        style: PearlTextStyle.displayMedium.tabularFigures,
                        color: Pearl.onSurface,
                        totalColor: Pearl.onSurfaceVariant
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(SetDetailLabels.progressDescription(progress, secretTotal: secretTotal))
                    // "Main set" says what 7/165 counts, next to the secret rares it leaves out (#218). Quieter than the
                    // count it explains, like the series line above (#221).
                    if let secretLine = SetDetailLabels.secretLine(progress, secretTotal: secretTotal) {
                        Text(secretLine)
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.onSurfaceVariant)
                            // Part of the count's spoken description above.
                            .accessibilityHidden(true)
                    }
                }
                .layoutPriority(1)
                valueColumn
            }
            .padding(.top, Spacing.xs)
            CompletionBar(
                owned: progress.base,
                total: progress.printedTotal,
                marks: setDetailMilestoneMarks
            )
            .padding(.top, Spacing.md)
        }
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.md)
    }

    @ViewBuilder
    private var valueColumn: some View {
        if let priced = value, priced.amountMinor > 0 {
            VStack(alignment: .trailing, spacing: 0) {
                // Above a partial sum, so it never reads as the set's whole worth, as on Collections (#221).
                if priced.unpricedCopies > 0 {
                    Text(String(localized: "collections_priced_copies"))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.trailing)
                }
                Text(Money.format(priced.amountMinor, currency: priced.currency))
                    .pearlText(.titleMedium)
                    .foregroundStyle(Pearl.onSurface)
                // "TCGplayer, Nov 20, 2026": market and date on one line while they fit, else on two, never "TCGplayer,"
                // alone (#250). Its oldest price once it sums more than one copy, as on Collections.
                JoinedText(
                    parts: [
                        SetDetailLabels.valueBasisName(priced.source),
                        SetDetailLabels.valueDate(priceDate, pricedCopies: priced.pricedCopies),
                    ].compactMap { $0 },
                    style: .bodySmall,
                    color: Pearl.onSurfaceVariant,
                    alignment: .trailing,
                    separator: ", "
                )
                // How many copies it covers when not all (#176, #218).
                if priced.unpricedCopies > 0 {
                    Text(SetDetailLabels.coverage(priced: priced.pricedCopies, total: priced.totalCopies))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, Spacing.md)
            .padding(.top, Spacing.xs)
        } else if !detail.copies.isEmpty {
            // Owned copies but no price in this market: say so, naming it, as the set's row on Collections does (#218).
            Text(SetDetailLabels.format("collections_not_priced", SetDetailLabels.marketName(source)))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, Spacing.md)
                .padding(.top, Spacing.xs)
        }
    }
}
