// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The price block of the card detail screen (Pearl study "Card details"), port of `PriceBox` in
/// `ui/collections/PriceViews.kt`. What it shows is `PriceBoxContent`; this draws it: the main price big under its
/// label, the other market's on a data row, the notes, and the links to the offers.
struct PriceBox: View {
    let prices: [CachedPriceEntity]
    let primary: PriceSource
    let finish: Finish
    let edition: Edition
    let cardLanguage: String
    var load: PriceLoad = .done
    var onRetry: () -> Void = {}
    var now: Instant = .now()

    @Environment(\.openURL) private var openURL
    @State private var noBrowser = false

    init(
        prices: [CachedPriceEntity], primary: PriceSource, finish: Finish, edition: Edition, cardLanguage: String,
        load: PriceLoad = .done, onRetry: @escaping () -> Void = {}, now: Instant = .now()
    ) {
        self.prices = prices
        self.primary = primary
        self.finish = finish
        self.edition = edition
        self.cardLanguage = cardLanguage
        self.load = load
        self.onRetry = onRetry
        self.now = now
    }

    var body: some View {
        let content = PriceBoxContent(
            prices: prices, primary: primary, finish: finish, edition: edition, cardLanguage: cardLanguage, load: load, now: now
        )
        VStack(alignment: .leading, spacing: 0) {
            switch content.body {
            case .noPrice(.loading):
                Text(PriceLabels.string("price_loading"))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            case .noPrice(.failed):
                StatusNotice(
                    PriceLabels.string("price_failed"),
                    tone: .error,
                    actionLabel: PriceLabels.string("price_retry"),
                    onAction: onRetry
                )
            case .noPrice(.none):
                Text(PriceLabels.string("price_none"))
                    .pearlText(.titleMedium)
                    .foregroundStyle(Pearl.onSurface)
                Text(PriceLabels.string("price_none_hint"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .padding(.top, Spacing.xs)
                    .fixedSize(horizontal: false, vertical: true)
            case let .quotes(first, second, notes):
                quotes(first: first, second: second, notes: notes)
            }
            if !content.links.isEmpty {
                // Moved back by the buttons' inner padding, so the first link starts on the text column above.
                FlowLayout(spacing: 0, lineSpacing: 0) {
                    ForEach(content.links, id: \.url) { link in
                        TextAction(link.label, external: true) { open(link.url) }
                    }
                }
                .padding(.top, Spacing.xs)
                .padding(.leading, -TextActionInset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // With no app for web links the link would open nothing; say so instead (#218).
        .alert(PriceLabels.string("price_no_browser"), isPresented: $noBrowser) {
            Button(PriceLabels.string("cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private func quotes(first: PriceQuote, second: PriceQuote?, notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The printing it prices goes with the label, not in a note under the other market's row (#218).
            JoinedText(parts: PriceLabels.quote(first), style: .bodySmall, color: Pearl.onSurfaceVariant)
            Text(Money.format(first.amountMinor, currency: first.currency))
                .pearlText(.displayMedium)
                .foregroundStyle(Pearl.onSurface)
                .padding(.top, Spacing.xxs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        Rectangle()
            .fill(Pearl.outlineVariant)
            .frame(height: 1)
            .padding(.top, Spacing.md)
        if let second {
            DataRow(label: PriceLabels.quote(second), value: Money.format(second.amountMinor, currency: second.currency))
        }
        ForEach(notes, id: \.self) { note in
            Text(note)
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.sm)
        }
    }

    private func open(_ link: String) {
        guard let url = URL(string: link) else { return }
        openURL(url) { accepted in
            if !accepted { noBrowser = true }
        }
    }
}

/// Price of a copy at the end of a list row, with a second line under it (the card language). Port of `QuoteColumn`.
/// With `totalCurrency`, a price in another currency says that it is not in the list's total: TCGplayer has no price
/// for a German copy, so a dollar total leaves out its euro price instead of converting it. `stacked` lays it out
/// start-aligned for a row that puts it under the details. `change` adds the weekly change of that price under it:
/// amounts with Pro (#173), the direction only without (#186).
struct QuoteColumn: View {
    let quote: PriceQuote?
    let secondLine: String
    var totalCurrency: String? = nil
    var stacked = false
    var change: (any WeeklyTrend)? = nil

    var body: some View {
        let outside = quote != nil && totalCurrency != nil && quote?.currency != totalCurrency
        let price = quote.map { Money.format($0.amountMinor, currency: $0.currency) } ?? "–"
        let priceColor = outside ? Pearl.onSurfaceVariant : Pearl.onSurface
        let notInTotal = outside ? PriceLabels.format("collections_quote_not_in_total", totalCurrency ?? "") : nil
        if stacked {
            // Under the row's details (#121): the price, then the notes on one line.
            VStack(alignment: .leading, spacing: 0) {
                Text(price).pearlText(.titleSmall).foregroundStyle(priceColor)
                if let change { WeeklyChangeLine(change: change) }
                JoinedText(parts: [secondLine, notInTotal].compactMap { $0 }, style: .bodySmall, color: Pearl.onSurfaceVariant)
            }
        } else {
            VStack(alignment: .trailing, spacing: 0) {
                Text(price).pearlText(.titleSmall).foregroundStyle(priceColor)
                // The short form fits the narrow column on one line; the stacked layout has room for the full one.
                if let change { WeeklyChangeLine(change: change, alignment: .trailing, short: true) }
                Text(secondLine)
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .multilineTextAlignment(.trailing)
                if let notInTotal {
                    Text(notInTotal)
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .multilineTextAlignment(.trailing)
                }
            }
            .frame(maxWidth: 128, alignment: .trailing)
            .padding(.leading, Spacing.sm)
        }
    }
}
