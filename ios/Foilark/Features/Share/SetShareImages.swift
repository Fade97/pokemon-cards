// SPDX-License-Identifier: GPL-3.0-or-later
import CoreText
import SwiftUI
import UIKit

// Port of the image half of android `SetShareViews.kt` (`SlotMapImage`, `MissingListImage`, `FittedChips`) and of
// `ShareCanvas` in `ui/share/ShareImages.kt`. The images are drawn in their own world: always Pearl light, text size 1,
// 360 × 640 pt (exported at 3x as 1080 × 1920 px). No card art goes in here (ADR 0009).

/// Every share image is 360 × 640 pt laid out at 3x: exactly 1080 × 1920 px, 9:16, the size story and short-video apps
/// expect, and sharp on any phone (`ShareImageSize`).
enum ShareImageSize {
    static let width: CGFloat = 360
    static let height: CGFloat = 640
    static let density: CGFloat = 3
    static let pixelWidth = 1080
    static let pixelHeight = 1920
    /// The share images' page padding.
    static let pagePadding: CGFloat = 24
}

/// The image's own world: always Pearl light, the default text size and the fixed share size, so every image looks the
/// same whatever the phone's theme, text size and screen. `content` fills the 360 × 640 pt page on the light background.
struct ShareCanvas<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: ShareImageSize.width, height: ShareImageSize.height, alignment: .topLeading)
            .foregroundStyle(Pearl.onSurface)
            .background(Pearl.background)
            .clipped()
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.legibilityWeight, .regular)
    }
}

/// The image of `tab` for `data`, as exported.
struct SetShareImage: View {
    let data: SetShareData
    let tab: SetShareTab
    /// Told how many numbers the missing-list image fits, for the sheet's caption (#250).
    var onFitted: (@MainActor @Sendable (Int) -> Void)?

    init(data: SetShareData, tab: SetShareTab, onFitted: (@MainActor @Sendable (Int) -> Void)? = nil) {
        self.data = data
        self.tab = tab
        self.onFitted = onFitted
    }

    var body: some View {
        switch tab {
        case .map: SlotMapImage(data: data)
        case .missing: MissingListImage(data: data, onFitted: onFitted)
        }
    }
}

/// Wordmark, set name with its languages, and how far the set is: the top of both images. Its rows go straight into the
/// page column, so its spacing is the column's (`ShareHeader`).
private struct ShareHeader: View {
    let data: SetShareData
    let overline: String

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            LumifoilWordmark()
            Spacer(minLength: 0)
            if let languages = data.languages {
                Text(languages).pearlText(.labelLarge).foregroundStyle(Pearl.onSurfaceVariant)
            }
        }
        Spacer().frame(height: Spacing.md)
        Text(overline).pearlText(.labelLarge).foregroundStyle(Pearl.onSurfaceVariant)
        Text(data.setName)
            .pearlText(.headlineSmall)
            .foregroundStyle(Pearl.onSurface)
            .lineLimit(2)
            .truncationMode(.tail)
        Text(SetShareLabels.progressText(data)).pearlText(.bodyMedium).foregroundStyle(Pearl.onSurface)
    }
}

// MARK: Slot map

/// The slot map: every number of the set as a square, owned filled in sea-glass, missing hollow, wishlist ones with a
/// sea-glass outline. The squares grow to fill the page, so small sets read at thumbnail size.
struct SlotMapImage: View {
    let data: SetShareData

    var body: some View {
        ShareCanvas {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                // Complete, the slot map is the certificate (#169): every square filled, and the day it was done. With
                // secret rares still open the main set is what is complete, so the image never says "Set complete"
                // above 42 empty squares (#250).
                ShareHeader(data: data, overline: SetShareLabels.mapOverline(data))
                if let completedOn = data.completedOn {
                    Text(SetShareLabels.completedOn(data, date: completedOn))
                        .pearlText(.titleMedium)
                        .foregroundStyle(Pearl.primary)
                }
                Spacer().frame(height: Spacing.sm)
                SlotGrid(slots: data.slots)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                HStack(spacing: Spacing.xs) {
                    LegendSquare(filled: true)
                    Text("set_share_legend_owned").pearlText(.labelMedium).foregroundStyle(Pearl.onSurfaceVariant)
                    Spacer().frame(width: Spacing.sm)
                    LegendSquare(filled: false)
                    Text("set_share_legend_missing").pearlText(.labelMedium).foregroundStyle(Pearl.onSurfaceVariant)
                    if data.anyWanted {
                        Spacer().frame(width: Spacing.sm)
                        LegendSquare(filled: false, wanted: true)
                        Text("set_share_legend_wanted").pearlText(.labelMedium).foregroundStyle(Pearl.onSurfaceVariant)
                    }
                }
                // With more than one language on the map, a filled square means a copy in any of them, not in each (#250).
                if data.multilingual {
                    Text("set_share_legend_any_language")
                        .pearlText(.labelMedium)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.xxs)
                }
            }
            .padding(ShareImageSize.pagePadding)
        }
    }
}

/// The squares of the map, as large as the room allows. Secret rares start a row of their own after a small gap, so the
/// map shows where 165 ends (#250).
private struct SlotGrid: View {
    let slots: [ShareSlot]

    var body: some View {
        GeometryReader { proxy in
            let main = slots.filter { !$0.secret }
            let secret = slots.filter(\.secret)
            let secretCount = main.isEmpty ? 0 : secret.count
            let width = Float(proxy.size.width)
            let height = Float(proxy.size.height)
            let columns = SetShare.gridColumns(count: slots.count, width: width, height: height, secret: secretCount)
            let cell = CGFloat(SetShare.cellSize(count: slots.count, columns: columns, width: width, height: height, secret: secretCount))
            let groups = secretCount > 0 ? [main, secret] : [slots]
            // A height-bound grid is narrower than the page: centred, like the legend's page margins.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Spacer().frame(height: cell * CGFloat(SetShare.secretGap)) }
                    ForEach(Array(rows(of: group, columns: columns).enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, slot in
                                SlotCell(slot: slot, size: cell)
                            }
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }

    private func rows(of group: [ShareSlot], columns: Int) -> [[ShareSlot]] {
        guard columns > 0 else { return [group] }
        return stride(from: 0, to: group.count, by: columns).map { Array(group[$0..<min($0 + columns, group.count)]) }
    }
}

private struct SlotCell: View {
    let slot: ShareSlot
    let size: CGFloat

    var body: some View {
        let gap = max(size * 0.08, 1)
        let shape = RoundedRectangle.pearl(size * 0.18)
        let side = max(size - gap, 0)
        ZStack {
            if slot.owned {
                shape.fill(Pearl.primary)
            } else if slot.wanted {
                shape.strokeBorder(Pearl.primary, lineWidth: max(size * 0.07, 1.5))
            } else {
                shape.strokeBorder(Pearl.outline, lineWidth: 1)
            }
            // As large as the cell allows, so the numbers read at a glance in the image and its preview; longer ids
            // (TG05, SWSH001) shrink to fit (#250).
            Text(verbatim: slot.label)
                .font(Font(PearlFonts.uiFont(size: size * 0.44, weight: slot.owned ? 600 : 400) as CTFont))
                .foregroundStyle(slot.owned ? Pearl.onPrimary : Pearl.onSurfaceVariant)
                .lineLimit(1)
                .minimumScaleFactor(0.2 / 0.44)
                .padding(.horizontal, gap / 2)
        }
        .frame(width: side, height: side)
        .frame(width: size, height: size)
    }
}

private struct LegendSquare: View {
    let filled: Bool
    var wanted = false

    var body: some View {
        let shape = RoundedRectangle.pearl(3)
        Group {
            if filled {
                shape.fill(Pearl.primary)
            } else if wanted {
                shape.strokeBorder(Pearl.primary, lineWidth: 2)
            } else {
                shape.strokeBorder(Pearl.outline, lineWidth: 1)
            }
        }
        .frame(width: 12, height: 12)
    }
}

// MARK: Missing list

/// The missing list: "These are the ones I need", then each missing card with its name (few missing) or a grid of
/// numbers (many). Wishlist ones carry a star. A complete set says so instead.
struct MissingListImage: View {
    let data: SetShareData
    var onFitted: (@MainActor @Sendable (Int) -> Void)?

    init(data: SetShareData, onFitted: (@MainActor @Sendable (Int) -> Void)? = nil) {
        self.data = data
        self.onFitted = onFitted
    }

    var body: some View {
        ShareCanvas {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ShareHeader(data: data, overline: String(localized: "set_share_missing_overline"))
                Spacer().frame(height: Spacing.sm)
                let lines = data.missingLines
                if lines.isEmpty {
                    Text("set_share_complete").pearlText(.headlineMedium).foregroundStyle(Pearl.primary)
                    Spacer(minLength: 0)
                } else {
                    Text(SetShareLabels.missingCount(data)).pearlText(.displaySmall).foregroundStyle(Pearl.onSurface)
                    Text("set_share_trade").pearlText(.bodyMedium).foregroundStyle(Pearl.onSurfaceVariant)
                    Spacer().frame(height: Spacing.sm)
                    Group {
                        if lines.count <= SetShare.namedLines {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                    NamedLine(line: line)
                                }
                                Spacer(minLength: 0)
                            }
                        } else {
                            FittedChips(lines: lines, onFitted: onFitted)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if data.anyWanted {
                        Text("set_share_wanted_note").pearlText(.labelMedium).foregroundStyle(Pearl.onSurfaceVariant)
                    }
                }
            }
            .padding(ShareImageSize.pagePadding)
        }
    }
}

private struct NamedLine: View {
    let line: MissingLine

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            Text(verbatim: line.number).pearlText(PearlTextStyle.labelLarge.tabularFigures).foregroundStyle(Pearl.onSurface)
            Text(verbatim: line.name ?? "")
                .pearlText(.bodyMedium)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if line.wanted {
                Text(verbatim: SetShare.wantedMark).pearlText(.labelLarge).foregroundStyle(Pearl.primary)
            }
        }
    }
}

/// What a chip of the layout below is.
private enum ChipRole: Sendable, Equatable {
    case chip
    /// The "+ N more prints" line for `N` hidden chips.
    case more(Int)
}

private struct ChipRoleKey: LayoutValueKey {
    static let defaultValue: ChipRole = .chip
}

/// The missing numbers as chips, as many as the image has room for, then "+ 40 more prints": measured, not a fixed
/// count, so long ids (SWSH050) never overfill the page (#250). `onFitted` gets how many it shows, for the caption.
///
/// The layout owns the decision: it places the chips that fit and the one "more" line that says how many are left, and
/// moves the rest out of its (clipped) bounds, so the image is the same in a live preview and in `ImageRenderer`.
private struct FittedChips: View {
    let lines: [MissingLine]
    let onFitted: (@MainActor @Sendable (Int) -> Void)?

    var body: some View {
        let shownLines = Array(lines.prefix(SetShare.numberChips))
        // The line says how many are left, whichever number of chips fits: one candidate per possible count.
        let hidden = (max(lines.count - shownLines.count, 0)...lines.count)
        FittedChipsLayout(total: lines.count, onFitted: onFitted) {
            ForEach(Array(shownLines.enumerated()), id: \.offset) { _, line in
                Chip(line: line).layoutValue(key: ChipRoleKey.self, value: .chip)
            }
            ForEach(Array(hidden), id: \.self) { rest in
                MoreLine(count: rest).layoutValue(key: ChipRoleKey.self, value: .more(rest))
            }
        }
        .clipped()
    }
}

private struct Chip: View {
    let line: MissingLine

    var body: some View {
        Text(verbatim: SetShare.chipLabel(line))
            .pearlText(PearlTextStyle.labelSmall.tabularFigures)
            .foregroundStyle(Pearl.onSurface)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(
                RoundedRectangle.pearl(4).strokeBorder(line.wanted ? Pearl.primary : Pearl.outlineVariant, lineWidth: 1)
            )
    }
}

private struct MoreLine: View {
    let count: Int

    var body: some View {
        Text(verbatim: SearchLabels.plural("receipt_more", count))
            .pearlText(.bodySmall)
            .foregroundStyle(Pearl.onSurfaceVariant)
    }
}

private struct FittedChipsLayout: Layout {
    let total: Int
    let onFitted: (@MainActor @Sendable (Int) -> Void)?

    struct Cache {
        var reported: Int?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private struct Arrangement {
        var chips: [Int] = []
        var more: [Int: Int] = [:]
        var positions: [CGPoint] = []
        var bottoms: [CGFloat] = []
        var moreHeight: CGFloat = 0
    }

    private func arrangement(width: CGFloat, subviews: Subviews) -> Arrangement {
        var result = Arrangement()
        var sizes: [CGSize] = []
        for (index, subview) in subviews.enumerated() {
            switch subview[ChipRoleKey.self] {
            case .chip:
                result.chips.append(index)
                sizes.append(subview.sizeThatFits(ProposedViewSize(width: width, height: nil)))
            case .more(let rest):
                result.more[rest] = index
                if result.moreHeight == 0 {
                    result.moreHeight = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height + Spacing.xs
                }
            }
        }
        let placed = MissingChips.place(sizes: sizes, width: width, gap: Spacing.xs)
        result.positions = placed.positions
        result.bottoms = placed.bottoms
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? ShareImageSize.width - 2 * ShareImageSize.pagePadding
        let height = proposal.height ?? arrangement(width: width, subviews: subviews).bottoms.last ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let layout = arrangement(width: bounds.width, subviews: subviews)
        let shown = MissingChips.shown(
            bottoms: layout.bottoms, total: total, maxHeight: bounds.height, moreHeight: layout.moreHeight
        )
        // Out of the bounds, which clip: a subview must be placed somewhere.
        let away = CGPoint(x: bounds.minX, y: bounds.maxY + 1000)
        for (position, index) in layout.chips.enumerated() {
            let point = position < shown
                ? CGPoint(x: bounds.minX + layout.positions[position].x, y: bounds.minY + layout.positions[position].y)
                : away
            subviews[index].place(at: point, anchor: .topLeading, proposal: .unspecified)
        }
        let rest = total - shown
        let chipsBottom = shown > 0 ? layout.bottoms[shown - 1] : 0
        for (count, index) in layout.more {
            let point = count == rest && rest > 0
                ? CGPoint(x: bounds.minX, y: bounds.minY + chipsBottom + (shown > 0 ? Spacing.xs : 0))
                : away
            subviews[index].place(at: point, anchor: .topLeading, proposal: .unspecified)
        }
        if let onFitted, cache.reported != shown {
            cache.reported = shown
            Task { @MainActor in onFitted(shown) }
        }
    }
}
