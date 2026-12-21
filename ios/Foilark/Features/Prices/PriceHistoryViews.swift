// SPDX-License-Identifier: GPL-3.0-or-later
import Charts
import FoilarkCore
import SwiftUI

/// Range chips, the change over the range and the chart; a line of text instead while there are fewer than two days.
/// Shared by the card detail (one printing's price) and the collections screen (the portfolio). Port of
/// `PriceHistoryBlock` in `ui/collections/PriceHistoryViews.kt`.
struct PriceHistoryBlock: View {
    let state: HistoryUiState
    let onRange: (HistoryRange) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
                ForEach(HistoryRange.allCases, id: \.self) { range in
                    ChoiceChip(range.chipLabel, selected: range == state.range) { onRange(range) }
                }
            }
            if let data = PriceChartData(points: state.points, currency: state.currency) {
                let change = HistoryChange(first: state.points[0], last: state.points[state.points.count - 1], currency: state.currency)
                Text(change.text)
                    .pearlText(.bodySmall.withWeight(600))
                    .foregroundStyle(color(change.direction))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Spacing.md)
                PriceChart(data: data)
                    .padding(.top, Spacing.sm)
                if state.status == .failed { note(PriceLabels.string("history_offline")) }
            } else {
                note(state.note)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Green up, red down, as the mockup's "+18,20 € this week"; the sign says it too, so colour is never the only signal.
    private func color(_ direction: PriceDirection) -> Color {
        switch direction {
        case .up: Pearl.positive
        case .down: Pearl.error
        case .flat: Pearl.onSurfaceVariant
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .pearlText(.bodySmall)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, Spacing.sm)
    }
}

/// A line over the range with the highest and lowest amount on the right and the first and last date under it, in
/// Swift Charts. Port of `PriceChart`: days are placed by date, so a gap in the data shows as a longer segment, drawn in
/// sea-glass, the action colour (ADR 0014), over a faint fill, between two rules at the highest and lowest amount.
/// On iOS a finger on the chart scrubs: a rule and a dot mark the nearest day and a label says its price and date.
/// VoiceOver hears the summary (`history_chart_description`) and gets the series as an audio graph.
struct PriceChart: View {
    let data: PriceChartData
    @State private var selectedDate: Date?
    @Environment(\.dynamicTypeSize) private var typeSize

    init(data: PriceChartData) {
        self.data = data
    }

    private static let height: CGFloat = 128

    var body: some View {
        let selected = selectedDate.map { data.entry(nearest: $0) }
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                chart(selected: selected)
                    .frame(height: Self.height)
                    .frame(maxWidth: .infinity)
                VStack(alignment: .trailing, spacing: 0) {
                    label(data.formattedAmount(data.maxMinor))
                    Spacer(minLength: 0)
                    label(data.formattedAmount(data.minMinor))
                }
                .frame(height: Self.height)
            }
            // The two dates go under each other at the accessibility sizes: side by side, both were cut to "Sep 14,…".
            (typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 0))) {
                label(PriceLabels.date(data.first.day))
                if !typeSize.isAccessibilitySize { Spacer(minLength: Spacing.sm) }
                label(PriceLabels.date(data.last.day))
            }
            .padding(.top, Spacing.xxs)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(data.accessibilitySummary())
        .accessibilityChartDescriptor(PriceChartDescriptor(data: data))
        .sensoryFeedback(.selection, trigger: selected?.id)
    }

    private func chart(selected: PriceChartData.Entry?) -> some View {
        let domain = data.yDomain
        return Chart {
            RuleMark(y: .value("High", domain.upperBound))
                .foregroundStyle(Pearl.outlineVariant)
                .lineStyle(StrokeStyle(lineWidth: 1))
            RuleMark(y: .value("Low", domain.lowerBound))
                .foregroundStyle(Pearl.outlineVariant)
                .lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(data.entries) { entry in
                AreaMark(
                    x: .value("Day", entry.date),
                    yStart: .value("Base", domain.lowerBound),
                    yEnd: .value("Price", entry.amount)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(Pearl.primary.opacity(0.08))
                LineMark(x: .value("Day", entry.date), y: .value("Price", entry.amount))
                    .interpolationMethod(.linear)
                    .foregroundStyle(Pearl.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let selected {
                RuleMark(x: .value("Selected", selected.date))
                    .foregroundStyle(Pearl.outline)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(data.scrubLabel(selected))
                            .pearlText(.labelSmall)
                            .foregroundStyle(Pearl.onSurface)
                            .padding(.horizontal, Spacing.sm)
                            .padding(.vertical, Spacing.xxs)
                            .background(Pearl.surfaceContainerHigh, in: RoundedRectangle.pearl(PearlShapes.small))
                    }
                PointMark(x: .value("Selected", selected.date), y: .value("Price", selected.amount))
                    .foregroundStyle(Pearl.primary)
                    .symbolSize(48)
            }
        }
        .chartXScale(domain: data.xDomain)
        .chartYScale(domain: domain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXSelection(value: $selectedDate)
    }

    private func label(_ text: String) -> some View {
        // Proportional figures: Schibsted's tabular set also widens `.` and `,`, which breaks up prices (ADR 0014).
        Text(text)
            .pearlText(.bodySmall)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
    }
}

/// The audio graph of a price chart: days on x, the amount on y.
struct PriceChartDescriptor: AXChartDescriptorRepresentable {
    let data: PriceChartData

    func makeChartDescriptor() -> AXChartDescriptor {
        let first = Double(data.first.day.epochDay)
        let last = Double(max(data.last.day.epochDay, data.first.day.epochDay + 1))
        let xAxis = AXNumericDataAxisDescriptor(
            title: PriceLabels.string("history_title"),
            range: first...last,
            gridlinePositions: []
        ) { value in
            PriceLabels.date(LocalDate(epochDay: Int64(value)))
        }
        let low = Double(data.minMinor) / 100
        let high = Double(max(data.maxMinor, data.minMinor + 1)) / 100
        let yAxis = AXNumericDataAxisDescriptor(
            title: PriceLabels.string("price_title"),
            range: low...high,
            gridlinePositions: []
        ) { value in
            data.formattedAmount(Int64((value * 100).rounded()))
        }
        let series = AXDataSeriesDescriptor(
            name: PriceLabels.string("history_title"),
            isContinuous: true,
            dataPoints: data.entries.map { AXDataPoint(x: Double($0.day.epochDay), y: $0.amount) }
        )
        return AXChartDescriptor(
            title: PriceLabels.string("history_title"),
            summary: data.accessibilitySummary(),
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [series]
        )
    }
}
