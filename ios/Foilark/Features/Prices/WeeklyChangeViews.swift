// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The arrow of a weekly change: `ic_trend_up`, `ic_trend_down` and `ic_trend_flat` of the Android app, drawn as
/// strokes in the 24 × 24 viewport like the Pearl icons.
struct TrendIconShape: Shape {
    let direction: PriceDirection

    private var pathData: String {
        switch direction {
        case .up: "M12,19V5M6,11l6,-6 6,6"
        case .down: "M12,5V19M6,13l6,6 6,-6"
        case .flat: "M5,12H19M13,6l6,6 -6,6"
        }
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let scaled = SVGPath.path(pathData).applying(CGAffineTransform(scaleX: scale, y: scale))
        return scaled.strokedPath(StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round))
    }
}

/// The weekly price change (#173) as one quiet line: an arrow, the signed amount and percentage, and "7 days"; for free
/// users (#186) the arrow and the direction in words only. Port of `WeeklyChangeLine`. Muted like the other secondary
/// text, never red or green: a quiet line on every row, not a ticker. The arrow, the sign and the words carry the
/// direction, and VoiceOver hears `WeeklyChangeTexts.description` instead of "minus" and symbols.
struct WeeklyChangeLine: View {
    let change: any WeeklyTrend
    var alignment: TextAlignment = .leading
    var short = false
    /// The arrow grows with the text, so it stays readable at large text sizes.
    @ScaledMetric(relativeTo: .footnote) private var iconSize: CGFloat = 15

    init(change: any WeeklyTrend, alignment: TextAlignment = .leading, short: Bool = false) {
        self.change = change
        self.alignment = alignment
        self.short = short
    }

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            TrendIconShape(direction: change.direction)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .frame(width: iconSize, height: iconSize)
            JoinedText(
                parts: short ? [WeeklyChangeTexts.shortText(change)] : WeeklyChangeTexts.parts(change),
                style: .bodySmall,
                color: Pearl.onSurfaceVariant,
                alignment: alignment
            )
            // Only the Pro short text ("+12% · 7 days") is meant to stay on one line; the free direction line is long and
            // wraps inside the price column instead of running over the row's details (c5).
            .fixedSize(horizontal: short && change is WeeklyChange, vertical: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WeeklyChangeTexts.description(change))
    }
}
