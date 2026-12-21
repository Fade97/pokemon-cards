// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// Set detail (ADR 0010, Pearl in ADR 0014): the set as a grid with one slot per number. Compact shows numbered slots,
/// owned solid and missing hollow; Cards shows small card images, missing ones grey and outlined in place. A missing
/// slot opens a bar at the bottom instead of a new screen, so the user can scan the grid quickly. Port of
/// `SetDetailScreen` in `SetDetailScreen.kt`.
///
/// - `onShare`: the share entry point (Android's Share action and the milestone's "Share certificate"). Nil hides
///   both; the set-share feature provides it through `EnvironmentValues.setDetailShare`.
/// - `layoutWidth`: lays the grid out in rows of a fixed width at full height, without a scroll view or lazy stacks,
///   for `ImageRenderer`, which draws neither.
struct SetDetailScreen: View {
    let model: SetDetailViewModel
    let onBack: () -> Void
    let onOpenCard: (_ cardId: String, _ language: String) -> Void
    var onShare: (@MainActor (SetDetailShare) -> Void)? = nil
    var layoutWidth: CGFloat? = nil
    /// Opens with the language sheet showing; for previews.
    var languageSheetShown = false

    @State private var languageSheet = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let state = model.state
        // The bar's two words go under each other at the accessibility sizes: side by side, "Share" broke to "Shar / e".
        let barActions = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        DetailScaffold(
            title: state.detail?.set.name ?? "",
            onBack: {
                // Back closes the missing-card bar first, then leaves the set (#101).
                if model.selectedSlot != nil { model.closeSelection() } else { onBack() }
            },
            actions: {
                if state.detail != nil {
                    barActions {
                    if let onShare {
                        TextAction(
                            String(localized: "set_share_action"),
                            accessibilityLabel: String(localized: "set_share_action_description")
                        ) {
                            if let share = model.share { onShare(share) }
                        }
                    }
                    TextAction(
                        NSLocalizedString(state.pinned ? "collections_unpin_set" : "collections_pin_set", comment: ""),
                        accessibilityLabel: NSLocalizedString(
                            state.pinned ? "collections_unpin_set_description" : "collections_pin_set_description", comment: ""
                        ),
                        action: { model.togglePinned() }
                    )
                    // The bar pads its actions by 4 pt; this puts the word's end on the 20 pt gutter (#218).
                    .padding(.trailing, Spacing.xs)
                    }
                }
            },
            bottomBar: {
                if let slot = model.selectedSlot, let detail = state.detail {
                    SetDetailMissingBar(
                        slot: slot,
                        printedTotal: detail.set.printedTotal,
                        onOpen: openAction(slot),
                        onClose: { model.closeSelection() }
                    )
                }
            },
            content: { content(state) }
        )
        .onAppear { if languageSheetShown { languageSheet = true } }
    }

    /// "Open card" in the bar, when the card is installed.
    private func openAction(_ slot: SetSlot) -> (() -> Void)? {
        guard let card = slot.card else { return nil }
        return { onOpenCard(card.id, card.language) }
    }

    @ViewBuilder
    private func content(_ state: SetDetailUiState) -> some View {
        if state.loading {
            Color.clear
        } else if let detail = state.detail {
            SetDetailGrid(
                model: model,
                state: state,
                detail: detail,
                onOpenCard: onOpenCard,
                onShare: onShare,
                layoutWidth: layoutWidth,
                languageSheet: $languageSheet
            )
        } else {
            PlaceholderText(String(localized: "collections_set_unknown"))
                .padding(Spacing.gutter)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The widest the content gets on an iPad, so the grid does not stretch across the whole detail pane.
private let setDetailColumnWidth: CGFloat = 960

/// The header, the control row and the slots, in one scroll.
private struct SetDetailGrid: View {
    let model: SetDetailViewModel
    let state: SetDetailUiState
    let detail: SetDetail
    let onOpenCard: (String, String) -> Void
    let onShare: (@MainActor (SetDetailShare) -> Void)?
    let layoutWidth: CGFloat?
    @Binding var languageSheet: Bool

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Filters and grid list every slot (buildSetSlots), secret rares included; the header counts the base set (#132).
        let shown = detail.slots.filteredBy(state.filter)
        let compact = state.mode == .compact
        let regular = sizeClass == .regular
        let content = VStack(alignment: .leading, spacing: 0) {
            // One header with its own spacing: the grid's row gap differs between Compact and Cards, and as separate
            // items the filters moved under the thumb when the view toggle was tapped (#218). The header-to-grid gap is
            // the same in both views (#221).
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if let milestone = model.milestone {
                    SetDetailMilestoneBanner(
                        milestone: milestone,
                        onShare: shareAction,
                        onDismiss: { model.dismissMilestone() }
                    )
                }
                SetDetailHeader(
                    detail: detail,
                    selectedLanguages: state.selectedLanguages,
                    value: state.value,
                    priceDate: state.priceDate,
                    source: state.source
                )
                SetDetailFilterRow(
                    state: state,
                    detail: detail,
                    onFilter: { model.setFilter($0) },
                    onLanguages: { languageSheet = true },
                    onMode: { model.setMode($0) },
                    onToggleLegend: { model.toggleLegend() }
                )
                if state.legendShown {
                    Text(NSLocalizedString(compact ? "collections_legend_compact" : "collections_legend_cards", comment: ""))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, Spacing.sm)
                }
            }
            .padding(.bottom, Spacing.md)
            if shown.isEmpty && state.filter != .all {
                // A filter with no slot says so instead of leaving an empty grid (#250).
                Text(NSLocalizedString(state.filter == .owned ? "collections_filter_owned_empty" : "collections_filter_missing_empty", comment: ""))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .padding(.vertical, Spacing.lg)
            }
            SetDetailSlotGrid(slots: shown, compact: compact, regular: regular, layoutWidth: layoutWidth) { slot in
                let pulse = model.claimPulse(slot, reduceMotion: reduceMotion)
                SetDetailPulseOnce(pulse: pulse) {
                    let selected = slot.localId == model.selectedSlot?.localId
                    if compact {
                        SetDetailCompactSlot(slot: slot, printedTotal: detail.set.printedTotal, selected: selected) {
                            open(slot)
                        }
                        .accessibilityIdentifier("set.slot.\(slot.localId)")
                    } else {
                        SetDetailCardSlot(
                            slot: slot, printedTotal: detail.set.printedTotal, photos: state.photos, selected: selected
                        ) {
                            open(slot)
                        }
                        .accessibilityIdentifier("set.slot.\(slot.localId)")
                    }
                }
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.bottom, Spacing.lg)
        .frame(maxWidth: setDetailColumnWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)

        Group {
            if layoutWidth == nil {
                PearlScrollView { content }
            } else {
                content.frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .sheet(isPresented: $languageSheet) {
            SetDetailLanguageSheet(
                languages: detail.languages,
                selected: state.selectedLanguages,
                onToggle: { model.toggleLanguage($0) }
            )
            .escapeDismisses()
        }
    }

    /// "Share certificate" on a completed set's banner, when there is a share entry point.
    private var shareAction: (() -> Void)? {
        guard let onShare else { return nil }
        return {
            if let context = model.share { onShare(context) }
        }
    }

    private func open(_ slot: SetSlot) {
        if let card = model.tap(slot) { onOpenCard(card.id, card.language) }
    }
}

/// The slots in a grid of equal columns: as many as fit the least width a slot may have, as Compose's
/// `GridCells.Adaptive`. Compact slots are at least 56 pt wide, five across on a 360 pt phone, and never under the 48 pt
/// touch height; card slots at least 76. Wider screens get wider minimums, so an iPad grid does not turn into a sea of
/// small squares.
private struct SetDetailSlotGrid<Cell: View>: View {
    let slots: [SetSlot]
    let compact: Bool
    let regular: Bool
    let layoutWidth: CGFloat?
    let cell: (SetSlot) -> Cell

    init(
        slots: [SetSlot], compact: Bool, regular: Bool, layoutWidth: CGFloat?,
        @ViewBuilder cell: @escaping (SetSlot) -> Cell
    ) {
        self.slots = slots
        self.compact = compact
        self.regular = regular
        self.layoutWidth = layoutWidth
        self.cell = cell
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var textScale: CGFloat = 1

    /// At the accessibility sizes the slots grow with the text (to at most 2.2×), so a number stays as large as it can
    /// without the grid turning into one column; at the other sizes it is the fixed width of Compose's adaptive cells.
    private var minimumWidth: CGFloat {
        let base: CGFloat = switch (compact, regular) {
        case (true, false): 56
        case (true, true): 72
        case (false, false): 76
        case (false, true): 104
        }
        return typeSize.isAccessibilitySize ? base * min(max(textScale, 1), 2.2) : base
    }

    private var horizontalSpacing: CGFloat { compact ? Spacing.xs : Spacing.sm }
    private var verticalSpacing: CGFloat { compact ? Spacing.xs : Spacing.md }

    var body: some View {
        if let layoutWidth {
            rows(in: min(layoutWidth, setDetailColumnWidth) - 2 * Spacing.gutter)
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: horizontalSpacing, alignment: .top)],
                alignment: .leading,
                spacing: verticalSpacing
            ) {
                ForEach(slots, id: \.localId) { slot in cell(slot) }
            }
        }
    }

    /// The same grid without lazy stacks.
    private func rows(in width: CGFloat) -> some View {
        let columns = max(1, Int((width + horizontalSpacing) / (minimumWidth + horizontalSpacing)))
        let chunks = stride(from: 0, to: slots.count, by: columns).map { Array(slots[$0..<min($0 + columns, slots.count)]) }
        return VStack(alignment: .leading, spacing: verticalSpacing) {
            ForEach(Array(chunks.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: horizontalSpacing) {
                    ForEach(row, id: \.localId) { slot in cell(slot).frame(maxWidth: .infinity) }
                    ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
        }
    }
}
