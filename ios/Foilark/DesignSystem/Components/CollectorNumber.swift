// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Pads a numeric collector number with zeros to the width of `printedTotal`, at least three digits ("006").
/// Ids like `TG05` or `SV-P 001` stay as they are.
func padCollectorNumber(_ localId: String, _ printedTotal: Int?) -> String {
    if localId.isEmpty || !localId.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .decimalNumber }) {
        return localId
    }
    let width = max(3, printedTotal.map { String($0).count } ?? 0)
    var digits = Substring(localId)
    while digits.first == "0" { digits = digits.dropFirst() }
    let trimmed = digits.isEmpty ? "0" : String(digits)
    return String(repeating: "0", count: max(0, width - trimmed.count)) + trimmed
}

/// "006/165" as plain text, or just "022" for a promo without a printed total.
func numberWithTotal(_ localId: String, _ printedTotal: Int?) -> String {
    let printed = printedTotal.flatMap { $0 > 0 ? $0 : nil }
    let number = padCollectorNumber(localId, printed)
    guard let printed else { return number }
    return number + "/" + padCollectorNumber(String(printed), printed)
}

/// What VoiceOver says for a collector number: "Number 006 of 165", or just the number without a total. Also for rows
/// that build one spoken label of their own.
func collectorNumberDescription(_ localId: String, _ printedTotal: Int?) -> String {
    // A printed total of 0 (promos) means none: "022", not "022/000".
    let printed = printedTotal.flatMap { $0 > 0 ? $0 : nil }
    let number = padCollectorNumber(localId, printed)
    guard let printed else { return number }
    let total = padCollectorNumber(String(printed), printed)
    return String(format: String(localized: "collector_number_description"), number, total)
}

/// "87/165" with the total muted and a little lighter; shared by `CollectorNumber` and count displays like set
/// completion (`numberOverTotal` on Android). Figures follow `style`; use `.tabularFigures` for fixed width.
struct NumberOverTotal: View {
    private let number: String
    private let total: String?
    private let style: PearlTextStyle
    private let color: Color
    private let totalColor: Color
    @ScaledMetric private var size: CGFloat
    @ScaledMetric private var lineHeight: CGFloat
    @Environment(\.legibilityWeight) private var legibilityWeight

    init(
        number: String,
        total: String?,
        style: PearlTextStyle,
        color: Color = Pearl.onSurface,
        totalColor: Color = Pearl.onSurfaceVariant
    ) {
        self.number = number
        self.total = total
        self.style = style
        self.color = color
        self.totalColor = totalColor
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.scale.textStyle)
        _lineHeight = ScaledMetric(wrappedValue: style.lineHeight, relativeTo: style.scale.textStyle)
    }

    var body: some View {
        let bold = legibilityWeight == .bold
        let font = style.font(scaledSize: size, bold: bold)
        let extra = lineHeight - style.uiFont(scaledSize: size, bold: bold).lineHeight
        let main = Text(number).font(font).foregroundStyle(color)
        let combined: Text
        if let total {
            let totalFont = style.withWeight(500).font(scaledSize: size, bold: bold)
            combined = main + Text("/" + total).font(totalFont).foregroundStyle(totalColor)
        } else {
            combined = main
        }
        return combined
            .tracking(style.tracking * size)
            .lineLimit(1)
            // At the accessibility sizes "006/165" at the display size is wider than the screen: it shrinks to fit
            // (never past 40 %), rather than ending in an ellipsis. The height follows the shrunk text.
            .minimumScaleFactor(0.4)
            .padding(.vertical, extra / 2)
    }
}

/// The collector number as the main type, e.g. `006/165`: the number in the style's weight, the printed total muted and
/// lighter. Figures are tabular so numbers line up. `localId` is padded to the width of the total (at least three
/// digits) when it is purely numeric; ids like `TG05` or `SV-P 001` stay as they are.
struct CollectorNumber: View {
    private let localId: String
    private let printedTotal: Int?
    private let style: PearlTextStyle
    private let color: Color
    private let totalColor: Color

    init(
        localId: String,
        printedTotal: Int?,
        style: PearlTextStyle = .displayLarge,
        color: Color = Pearl.onSurface,
        totalColor: Color = Pearl.onSurfaceVariant
    ) {
        self.localId = localId
        self.printedTotal = printedTotal
        self.style = style
        self.color = color
        self.totalColor = totalColor
    }

    var body: some View {
        let printed = printedTotal.flatMap { $0 > 0 ? $0 : nil }
        NumberOverTotal(
            number: padCollectorNumber(localId, printed),
            total: printed.map { padCollectorNumber(String($0), $0) },
            style: style.tabularFigures,
            color: color,
            totalColor: totalColor
        )
        // Spoken as one label: "Number 006 of 165".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(collectorNumberDescription(localId, printedTotal))
    }
}
