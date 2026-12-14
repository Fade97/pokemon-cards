// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI
import UIKit

/// The widest the review content gets on an iPad; wider than that the rows would stretch across the detail pane.
private let reviewColumnWidth: CGFloat = 960

/// Review queue (#9, Pearl review in `design/mockups/lumifoil`, #98): one unsure scan at a time with the crop, the chosen
/// card's collector number in large type, the top-3 matches, then finish, edition and condition as the user's choice
/// (the camera detects none of them), and quantity. Confirm adds the copy and offers Undo, which puts the item back in
/// the queue; Skip moves the card to the back of the queue, where it waits for a later pass. Port of
/// `ui/review/ReviewScreen.kt`. On an iPad (regular width) the form has two columns: the matches, and the choices.
///
/// - `scrollable`: false lays the form out at full height without a scroll view, for `ImageRenderer`.
/// - `startComparing`: opens the side-by-side comparison at the start (the screenshot test).
struct ReviewScreen: View {
    let model: ReviewViewModel
    let onBack: () -> Void
    let onFindCard: (ReviewItem) -> Void
    var scrollable = true

    /// The item whose comparison is open; `Self.currentItem` is whichever item is in front (the screenshot test).
    @State private var comparingItem: Int64?
    private static let currentItem = Int64.min
    /// The footer's "Edit copy" scrolls the form to the choices and moves focus to the first one (#218, #250).
    @State private var editRequest = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let state = model.state
        GeometryReader { proxy in
            ZStack {
                DetailScaffold(
                    title: String(localized: "review_title"),
                    onBack: onBack,
                    backDescription: String(localized: "review_back"),
                    actions: { counter(state) },
                    // At the accessibility sizes the footer takes at most 45 % of the screen and scrolls inside that, so
                    // the form above it keeps room.
                    bottomBar: { bottomBar(state, maxHeight: typeSize.isAccessibilitySize ? proxy.size.height * 0.45 : nil) },
                    content: { content(state) }
                )
                if let item = state.current, comparingItem == item.id || comparingItem == Self.currentItem {
                    ReviewCompareDialog(item: item, chosen: chosen(in: item, draft: state.draft)) { comparingItem = nil }
                }
            }
        }
    }

    init(
        model: ReviewViewModel,
        onBack: @escaping () -> Void,
        onFindCard: @escaping (ReviewItem) -> Void,
        scrollable: Bool = true,
        startComparing: Bool = false
    ) {
        self.model = model
        self.onBack = onBack
        self.onFindCard = onFindCard
        self.scrollable = scrollable
        _comparingItem = State(initialValue: startComparing ? Self.currentItem : nil)
    }

    private func chosen(in item: ReviewItem, draft: ReviewDraft) -> ReviewCandidate? {
        item.candidates.first { $0.rank == draft.rank } ?? item.candidates.first
    }

    // MARK: Bar

    @ViewBuilder
    private func counter(_ state: ReviewUiState) -> some View {
        if state.current != nil {
            Text(ReviewLabels.position(state.position, of: state.total))
                .pearlText(.labelLarge)
                .foregroundStyle(Pearl.onSurfaceVariant)
                // The bar pads its actions by 4 pt: this ends the counter on the 20 pt gutter (#218).
                .padding(.trailing, Spacing.lg)
        }
    }

    // MARK: Footer

    @ViewBuilder
    private func bottomBar(_ state: ReviewUiState, maxHeight: CGFloat?) -> some View {
        let item = state.current
        if item != nil || model.undo != nil {
            VStack(spacing: 0) {
                Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
                let footer = VStack(spacing: 0) {
                    if let undo = model.undo { ReviewUndoBar(undo: undo, onUndo: { model.undoConfirm() }) }
                    if let item {
                        ReviewFooter(
                            draft: state.draft,
                            card: chosen(in: item, draft: state.draft).map {
                                // The set or language too when that is what tells the matches apart (#250).
                                ReviewLabels.chosenCard($0, differences: candidateDifferences(item.candidates))
                            },
                            target: model.target?.name,
                            saving: state.saving,
                            saveFailed: state.saveFailed,
                            onChange: { editRequest += 1 },
                            onSkip: { model.skip() },
                            onConfirm: { model.confirm() }
                        )
                    }
                }
                .frame(maxWidth: reviewColumnWidth)
                .frame(maxWidth: .infinity)
                if let maxHeight {
                    ViewThatFits(in: .vertical) {
                        footer
                        ScrollView { footer }
                    }
                    .frame(maxHeight: maxHeight)
                } else {
                    footer
                }
            }
            .background(Pearl.surfaceContainerLow)
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ state: ReviewUiState) -> some View {
        Group {
            if state.loading {
                Color.clear
            } else if let item = state.current {
                ReviewItemForm(
                    item: item,
                    draft: state.draft,
                    model: model,
                    saving: state.saving,
                    scrollable: scrollable,
                    editRequest: editRequest,
                    onFindCard: { onFindCard(item) },
                    onCompare: { comparingItem = item.id }
                )
                // Each item starts at the top; its own scroll state, not the previous card's.
                .id(item.id)
                // Starts the item's short settle time, so a tap meant for the last card can't act on it (#248).
                .task(id: item.id) { model.onShown(item.id) }
            } else {
                ReviewDone(
                    state: state, scrollable: scrollable, onBack: onBack,
                    onAgain: { model.reviewSkippedAgain() }, onSample: { model.addSampleItems() }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The form that is taller than the screen (a screenshot, where nothing scrolls) never pushes the footer away.
        .clipped()
        .overlay(alignment: .bottom) { if state.current != nil { FooterFade() } }
    }
}

// MARK: - Item form

private struct ReviewItemForm: View {
    let item: ReviewItem
    let draft: ReviewDraft
    let model: ReviewViewModel
    let saving: Bool
    let scrollable: Bool
    let editRequest: Int
    let onFindCard: () -> Void
    let onCompare: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var firstChoiceFocused: Bool

    private static let choicesID = "review-choices"

    private var chosen: ReviewCandidate? {
        item.candidates.first { $0.rank == draft.rank } ?? item.candidates.first
    }

    private var differences: CandidateDifferences { candidateDifferences(item.candidates) }

    var body: some View {
        if scrollable {
            ScrollViewReader { proxy in
                PearlScrollView { form }
                    .onChange(of: editRequest) {
                        withPearlAnimation(reduced: reduceMotion) { proxy.scrollTo(Self.choicesID, anchor: .top) }
                        firstChoiceFocused = true
                    }
            }
        } else {
            form.frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private var form: some View {
        Group {
            if sizeClass == .regular {
                HStack(alignment: .top, spacing: Spacing.xl) {
                    VStack(alignment: .leading, spacing: Spacing.sm) { header; notice; matches }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: Spacing.sm) { choices; removeActions }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: Spacing.sm) { header; notice; matches; choices; removeActions }
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: reviewColumnWidth, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    // MARK: Header

    private var header: some View {
        // At the accessibility sizes the scan sits above the card's texts: beside them they wrapped to a few letters.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Spacing.lg))
        return layout {
            // Tap to see the scan large, next to the card Confirm would add (#161). The expand mark says the scan
            // opens the side-by-side comparison, not only to VoiceOver (#221).
            Button(action: onCompare) {
                CropImageView(url: item.cropURL)
                    .frame(width: 76)
                    .clipShape(RoundedRectangle.pearl(PearlShapes.small))
                    .overlay(alignment: .bottomTrailing) { ExpandMark(size: 14).padding(Spacing.xs) }
                    .focusRing(RoundedRectangle.pearl(PearlShapes.small))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "review_crop"))
            .accessibilityHint(String(localized: "review_crop_enlarge"))
            .accessibilityAddTraits(.isButton)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if let chosen {
                    // The card that Confirm will add, number first: the easiest thing to check against the card.
                    CollectorNumber(localId: chosen.card.localId, printedTotal: chosen.set.printedTotal, style: .displayMedium)
                    Text(chosen.card.name)
                        .pearlText(.titleMedium)
                        .foregroundStyle(Pearl.onSurface)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(ReviewLabels.setAndLanguage(set: chosen.set.name, language: chosen.card.language))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                }
                // Only when it says something the big number above doesn't: the read number differs from the card's.
                let shown = chosen.map { numberWithTotal($0.card.localId, $0.set.printedTotal) }
                if let read = item.entity.numberRead, read != shown {
                    Text(String(format: String(localized: "review_number_read"), read))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var notice: some View {
        StatusNotice(ReviewLabels.explanation(reason: item.entity.reason, differences: differences))
    }

    // MARK: Matches

    private var matches: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            // None of the matches is right (#129): search for the card, keeping this scan and the choices below. Next
            // to the heading, so the way out shows on the first screen at any font size (#218). The notice above
            // already sets it apart: no top of its own (#250).
            SectionHeader(
                ReviewLabels.text(item.candidates.count > 1 ? "review_best_matches" : "review_card"),
                snug: true
            ) {
                TextAction(
                    String(localized: "review_find_card_short"),
                    enabled: !saving,
                    accessibilityLabel: String(localized: "review_find_card_description"),
                    action: onFindCard
                )
                .offset(x: TextActionInset)
            }
            // A tighter gap than the form's: with the two-line notice, all three matches still clear the footer at 1.3x.
            VStack(spacing: Spacing.xs) {
                ForEach(item.candidates, id: \.rank) { candidate in
                    ReviewCandidateRow(
                        candidate: candidate,
                        differences: differences,
                        selected: candidate.rank == draft.rank,
                        enabled: !saving,
                        onSelect: { model.selectCandidate(candidate.rank) }
                    )
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: Choices

    private var choices: some View {
        // The heading sits right on its explanation, so both clear the footer on the first screen (#218).
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SectionHeader(String(localized: "variant_your_choice"), dense: true)
            Text(String(localized: "variant_not_detected"))
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurfaceVariant)
            VariantChoices(
                finishes: finishOrder(chosen?.card.printings),
                finish: draft.finish,
                edition: draft.edition,
                condition: draft.condition,
                finishChosen: draft.finishChosen,
                editionChosen: draft.editionChosen,
                conditionChosen: draft.conditionChosen,
                onFinish: { model.setFinish($0) },
                onEdition: { model.setEdition($0) },
                onCondition: { model.setCondition($0) },
                enabled: !saving,
                firstChoiceFocus: $firstChoiceFocused
            )
            ReviewQuantityRow(quantity: draft.quantity, enabled: !saving, onQuantity: { model.changeQuantity($0) })
                .padding(.top, Spacing.sm)
        }
        .id(Self.choicesID)
    }

    private var removeActions: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            // The last action ends clear of the footer fade at the end of the scroll (#221).
            TextAction(String(localized: "review_discard"), enabled: !saving, alignToText: true) { model.discard() }
                .padding(.top, Spacing.sm)
                .padding(.bottom, model.collectsNotCards ? 0 : FooterFadeHeight)
            // Debug builds only (#244): the crop goes to training as a negative, apart from "Remove", which also covers
            // real cards not worth keeping (blurred, cut off).
            if model.collectsNotCards {
                TextAction(String(localized: "review_not_a_card"), enabled: !saving, alignToText: true) { model.notACard() }
                    .padding(.bottom, FooterFadeHeight)
            }
        }
    }
}

// MARK: - Variant choices

/// Finish, edition and condition as choice chips, each group headed with its state: "default" until the user picks one,
/// "your choice" after, or "check this" when the item needs a pick before Confirm. Shared with the Scan screen's sheet
/// for the latest card (Android `VariantChoices`).
struct VariantChoices: View {
    /// The finish chips in order: the card's printed finishes first (`finishOrder`).
    let finishes: [Finish]
    let finish: Finish?
    let edition: Edition?
    let condition: Condition
    let finishChosen: Bool
    let editionChosen: Bool
    let conditionChosen: Bool
    let onFinish: (Finish) -> Void
    let onEdition: (Edition) -> Void
    let onCondition: (Condition) -> Void
    /// False while the card is being saved: the chips look and read as off, as they are (#250).
    var enabled = true
    /// Attached to the first finish chip, so a caller can move focus into the choices (#250).
    var firstChoiceFocus: FocusState<Bool>.Binding?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ReviewChoiceGroup(
                title: String(localized: "variant_finish"), values: finishes, selected: finish, chosen: finishChosen,
                label: ReviewLabels.finish, onSelect: onFinish, enabled: enabled, focus: firstChoiceFocus
            )
            ReviewChoiceGroup(
                title: String(localized: "variant_edition"), values: Edition.allCases, selected: edition, chosen: editionChosen,
                label: ReviewLabels.edition, onSelect: onEdition, enabled: enabled, focus: nil
            )
            ReviewChoiceGroup(
                title: String(localized: "variant_condition"), values: Condition.allCases, selected: condition, chosen: conditionChosen,
                label: ReviewLabels.condition, onSelect: onCondition, enabled: enabled, focus: nil
            )
        }
    }
}

private struct ReviewChoiceGroup<Value: Hashable>: View {
    let title: String
    let values: [Value]
    let selected: Value?
    let chosen: Bool
    let label: (Value) -> String
    let onSelect: (Value) -> Void
    let enabled: Bool
    let focus: FocusState<Bool>.Binding?

    var body: some View {
        let state = ReviewLabels.choiceState(selected: selected != nil, chosen: chosen)
        VStack(alignment: .leading, spacing: 0) {
            // The title and its state are one heading.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(title).pearlText(.titleSmall).foregroundStyle(Pearl.onSurface)
                Text(String(localized: "variant_state_separator") + state)
                    .pearlText(.labelMedium)
                    .foregroundStyle(selected == nil ? Pearl.tertiary : Pearl.onSurfaceVariant)
            }
            .padding(.top, Spacing.sm)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    chip(value, first: index == 0)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func chip(_ value: Value, first: Bool) -> some View {
        let chip = ChoiceChip(label(value), selected: value == selected, enabled: enabled) { onSelect(value) }
        if first, let focus { chip.focused(focus) } else { chip }
    }
}

// MARK: - Candidate row

/// One candidate: number, name, then set and language, with the parts that tell the candidates apart (`differences`) in
/// strong type (#161). No similarity score: it reads as precision it doesn't have; Lab keeps it.
private struct ReviewCandidateRow: View {
    let candidate: ReviewCandidate
    let differences: CandidateDifferences
    let selected: Bool
    let enabled: Bool
    let onSelect: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var spoken: String {
        [
            collectorNumberDescription(candidate.card.localId, candidate.set.printedTotal),
            candidate.card.name,
            candidate.set.name,
            SearchLabels.languageName(candidate.card.language),
        ].joined(separator: ", ")
    }

    var body: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let numberColor: Color = selected
            ? Pearl.primary
            : differences.number || !(differences.set || differences.language) ? Pearl.onSurface : Pearl.onSurfaceVariant
        Button(action: onSelect) {
            HStack(spacing: Spacing.md) {
                CardImage(
                    source: CardImageSource.choose(
                        imageBase: candidate.card.imageUrl, ownPhotoCopyUuid: nil, preferOwnPhoto: false, quality: .low
                    ),
                    localId: candidate.card.localId,
                    printedTotal: candidate.set.printedTotal
                )
                .frame(width: 40)
                .clipShape(RoundedRectangle.pearl(PearlShapes.extraSmall))

                VStack(alignment: .leading, spacing: 0) {
                    CollectorNumber(
                        localId: candidate.card.localId, printedTotal: candidate.set.printedTotal,
                        style: .titleLarge, color: numberColor
                    )
                    Text(candidate.card.name)
                        .pearlText(.titleSmall)
                        .foregroundStyle(Pearl.onSurface)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    ReviewSetAndLanguageLine(
                        setName: candidate.set.name,
                        language: SearchLabels.languageName(candidate.card.language),
                        strongSet: differences.set,
                        strongLanguage: differences.language
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if candidate.isPickedByHand {
                    Text(String(localized: "review_picked_by_hand"))
                        .pearlText(.labelLarge)
                        .foregroundStyle(selected ? Pearl.primary : Pearl.onSurfaceVariant)
                }
            }
            // Little vertical padding: the three lines and the 64 pt minimum already give the row its height, and at
            // 1.3x all three matches then clear the footer under the two-line notice (#250).
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(selected ? Pearl.secondaryContainer : Pearl.surfaceContainerLow, in: shape)
            .overlay(shape.strokeBorder(selected ? Pearl.primary : Pearl.outline, lineWidth: selected ? 2 : 1))
            .contentShape(shape)
            .focusRing(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
        // Dimmed while the card is being saved, like the chips and buttons around it (#250).
        .opacity(enabled ? 1 : 0.38)
        // One label: merged, the number's own description would replace the name, set and language (#218).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// "151, German" with the set and the language in strong type when they are what tells the candidates apart. Two lines
/// at most, so a long set name never pushes the language, often the deciding clue, out of view.
private struct ReviewSetAndLanguageLine: View {
    let setName: String
    let language: String
    let strongSet: Bool
    let strongLanguage: Bool
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = PearlTypography.bodySmall.size
    /// Bold Text: the strong runs get the same step heavier as the rest of the line (`pearlText`, review d5b).
    @Environment(\.legibilityWeight) private var legibilityWeight

    var body: some View {
        let line = String(format: String(localized: "review_set_language"), setName, language)
        let strongFont = PearlTypography.bodySmall.withWeight(600).font(scaledSize: size, bold: legibilityWeight == .bold)
        let marks = Self.strongMarks(line, setName: strongSet ? setName : nil, language: strongLanguage ? language : nil)
        runs(of: line, marks: marks)
            .reduce(Text("")) { text, run in
                text + (run.strong
                    ? Text(run.text).font(strongFont).foregroundStyle(Pearl.onSurface)
                    : Text(run.text))
            }
            .pearlText(.bodySmall)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .lineLimit(2)
            .truncationMode(.tail)
    }

    private struct Run {
        var text: String
        var strong: Bool
    }

    /// Which UTF-16 positions of `line` are strong: the first occurrence of the set name, the last of the language.
    static func strongMarks(_ line: String, setName: String?, language: String?) -> [Bool] {
        let text = line as NSString
        var marks = [Bool](repeating: false, count: text.length)
        if let setName, !setName.isEmpty {
            let range = text.range(of: setName)
            if range.location != NSNotFound { for i in range.location..<(range.location + range.length) { marks[i] = true } }
        }
        if let language, !language.isEmpty {
            let range = text.range(of: language, options: .backwards)
            if range.location != NSNotFound { for i in range.location..<(range.location + range.length) { marks[i] = true } }
        }
        return marks
    }

    private func runs(of line: String, marks: [Bool]) -> [Run] {
        let text = line as NSString
        var out: [Run] = []
        var start = 0
        while start < text.length {
            var end = start
            while end < text.length, marks[end] == marks[start] { end += 1 }
            out.append(Run(text: text.substring(with: NSRange(location: start, length: end - start)), strong: marks[start]))
            start = end
        }
        return out
    }
}

// MARK: - Compare dialog

/// The scan large, next to the picture of the card Confirm would add (#161), so a worn corner or a language mark can be
/// checked without squinting at the small crop. Tap anywhere, or the close action, to close.
private struct ReviewCompareDialog: View {
    let item: ReviewItem
    let chosen: ReviewCandidate?
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            // Material's dialog scrim.
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            Button(action: onDismiss) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    picture(
                        CropImageView(url: item.cropURL, fill: false),
                        description: String(localized: "review_crop"),
                        caption: String(localized: "review_compare_scan")
                    )
                    if let chosen {
                        let label = numberWithTotal(chosen.card.localId, chosen.set.printedTotal)
                        picture(
                            CardImage(
                                source: CardImageSource.choose(
                                    imageBase: chosen.card.imageUrl, ownPhotoCopyUuid: nil, preferOwnPhoto: false, quality: .high
                                ),
                                localId: chosen.card.localId,
                                printedTotal: chosen.set.printedTotal
                            ),
                            description: String(
                                format: String(localized: "review_compare_card_description"), chosen.card.name, label
                            ),
                            caption: label
                        )
                    }
                }
                .padding(Spacing.md)
                .background(Pearl.surface, in: RoundedRectangle.pearl(PearlShapes.extraLarge))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Spacing.gutter)
            .frame(maxWidth: 560 + 2 * Spacing.gutter)
            .accessibilityAction(named: String(localized: "review_compare_close"), onDismiss)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(String(localized: "review_crop_enlarge"))
    }

    private func picture<Picture: View>(_ image: Picture, description: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            image
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle.pearl(PearlShapes.small))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(description)
            Text(caption)
                .pearlText(.labelLarge)
                .foregroundStyle(Pearl.onSurfaceVariant)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - Undo, quantity

/// After Confirm: which card was added, with Undo. Undo puts the item back in the queue with the same choices.
private struct ReviewUndoBar: View {
    let undo: ReviewUndo
    let onUndo: () -> Void

    var body: some View {
        let card = undo.candidate
        let title = "\(numberWithTotal(card.card.localId, card.set.printedTotal)) \(card.card.name)"
        let added = String(format: String(localized: "review_added"), title)
        HStack {
            Text(added)
                .pearlText(.bodyMedium)
                .foregroundStyle(Pearl.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextAction(
                String(localized: "scan_undo"),
                accessibilityLabel: String(format: String(localized: "review_undo_description"), title),
                action: onUndo
            )
        }
        .padding(.leading, Spacing.gutter)
        .padding(.trailing, Spacing.sm)
        .padding(.top, Spacing.xs)
        // A polite live region: VoiceOver says what was added without taking the focus.
        .onAppear { UIAccessibility.post(notification: .announcement, argument: added) }
    }
}

/// How many of the card to add; in the form under the choices, so the footer keeps only what Confirm saves.
private struct ReviewQuantityRow: View {
    let quantity: Int
    let enabled: Bool
    let onQuantity: (Int) -> Void

    var body: some View {
        HStack {
            Text(String(localized: "review_quantity"))
                .pearlText(.titleSmall)
                .foregroundStyle(Pearl.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
            ReviewQuantityButton(
                icon: .remove, description: String(localized: "review_quantity_less"), enabled: enabled && quantity > 1
            ) { onQuantity(-1) }
            Text(String(quantity))
                .pearlText(.titleLarge)
                .foregroundStyle(Pearl.onSurface)
                .frame(minWidth: 56)
                .multilineTextAlignment(.center)
                .accessibilityLabel(String(localized: "review_quantity"))
                .accessibilityValue(String(quantity))
            ReviewQuantityButton(icon: .add, description: String(localized: "review_quantity_more"), enabled: enabled) { onQuantity(1) }
        }
    }
}

private struct ReviewQuantityButton: View {
    let icon: PearlIcon
    let description: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PearlIconView(icon)
                .foregroundStyle(enabled ? Pearl.primary : Pearl.onSurface.opacity(0.38))
                .frame(width: Spacing.touchTarget, height: Spacing.touchTarget)
                // A disabled button's outline dims with its icon, as on the secondary buttons (#250).
                .overlay(Circle().strokeBorder(enabled ? Pearl.outline : Pearl.onSurface.opacity(0.12), lineWidth: 1))
                .contentShape(Circle())
                .focusRing(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
        .accessibilityLabel(description)
    }
}

// MARK: - Footer

/// Skip and Confirm, with one line above them saying what Confirm saves ("Confirm adds 1× Holo, Near mint.") and an
/// "Edit copy" that scrolls to the choices, so they are never accepted unseen (#218).
private struct ReviewFooter: View {
    let draft: ReviewDraft
    /// The chosen card, "025/165 Pikachu": named in the summary, so it shows while the form is scrolled (#250).
    let card: String?
    let target: String?
    /// The item's confirmation is being written: the buttons wait and Confirm says so (#248, #250).
    let saving: Bool
    /// The last confirmation of this item failed: said right above Confirm, where the user tapped (#248, #250).
    let saveFailed: Bool
    let onChange: () -> Void
    let onSkip: () -> Void
    let onConfirm: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let enabled = !saving
        // At the accessibility sizes the summary, "Edit copy" and the two buttons go under each other, whole.
        let stacked = typeSize.isAccessibilitySize
        let summaryLayout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        let buttons = stacked
            ? AnyLayout(VStackLayout(spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        let buttonRow = buttons {
            SecondaryButton(String(localized: "review_skip"), enabled: enabled, fillWidth: true, action: onSkip)
            PrimaryButton(
                ReviewLabels.text(saving ? "review_confirm_saving" : "review_confirm"),
                enabled: enabled && draft.canConfirm,
                fillWidth: true,
                action: onConfirm
            )
        }
        let failedNotice = saveFailed
            ? StatusNotice(String(localized: "review_confirm_failed"), tone: .error).accessibilitySortPriority(1)
            : nil
        // Little top padding: the button's 48 pt touch height already spaces the summary line (#218).
        VStack(alignment: .leading, spacing: Spacing.sm) {
            // The buttons come first at the accessibility sizes, so that the part of the footer that scrolls is the summary.
            if stacked {
                failedNotice
                buttonRow
            }
            summaryLayout {
                Text(ReviewLabels.confirmSummary(draft: draft, card: card) ?? String(localized: "review_pick_variant"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(draft.variantMissing ? Pearl.tertiary : Pearl.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // "Edit copy", not "Change": it opens the copy's details, not another match (#250).
                TextAction(
                    String(localized: "review_edit_copy"),
                    enabled: enabled,
                    accessibilityLabel: String(localized: "review_change_description"),
                    action: onChange
                )
                .offset(x: stacked ? 0 : TextActionInset)
            }
            // VoiceOver reads the footer in the default layout's order at every size (review d5b): what Confirm saves,
            // "Edit copy", the target, then the failure and the buttons, even where the buttons are drawn first.
            .accessibilityElement(children: .contain)
            .accessibilitySortPriority(3)
            // The scan target chosen on the Scan screen (#139); only said when it is more than All Cards.
            if let target {
                Text(String(format: String(localized: "review_adds_to"), target))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .accessibilitySortPriority(2)
            }
            if !stacked {
                failedNotice
                buttonRow
            }
        }
        .accessibilityElement(children: .contain)
        .padding(.leading, Spacing.gutter)
        .padding(.trailing, Spacing.gutter)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.md)
    }
}

// MARK: - Done

/// Nothing left in this pass: the empty queue, or a finished pass with its summary and the way back to skipped cards.
private struct ReviewDone: View {
    let state: ReviewUiState
    let scrollable: Bool
    let onBack: () -> Void
    let onAgain: () -> Void
    let onSample: () -> Void

    var body: some View {
        if scrollable {
            PearlScrollView { column }
        } else {
            column
        }
    }

    private var column: some View {
        let empty = state.confirmed == 0 && state.skipped == 0
        return VStack(alignment: .leading, spacing: Spacing.md) {
                Text(ReviewLabels.text(empty ? "review_empty_title" : "review_done"))
                    .pearlText(.headlineMedium)
                    .foregroundStyle(Pearl.onSurface)
                    .accessibilityAddTraits(.isHeader)
                if empty {
                    Text(String(localized: "review_empty"))
                        .pearlText(.bodyLarge)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                } else {
                    Text(ReviewLabels.doneSummary(confirmed: state.confirmed, skipped: state.skipped))
                        .pearlText(.bodyLarge)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                }
                PrimaryButton(String(localized: "review_back_to_scanning"), fillWidth: true, action: onBack)
                if state.waiting > 0 {
                    Text(String(localized: "review_skipped_wait"))
                        .pearlText(.bodyMedium)
                        .foregroundStyle(Pearl.onSurface)
                    SecondaryButton(String(localized: "review_again"), fillWidth: true, action: onAgain)
                }
                #if DEBUG
                if empty {
                    TextAction(String(localized: "review_debug_sample"), action: onSample)
                        .padding(.top, Spacing.lg)
                }
                #endif
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.xl)
        .frame(maxWidth: 560, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .top)
    }
}
