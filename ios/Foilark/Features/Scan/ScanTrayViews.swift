// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

// The tray under the camera (Android `ScanScreen.kt` Tray, LatestScan, FirstGoalCard, MilestoneCard, ScanTargetChip,
// ReviewQueueButton).

/// The latest card first (its collector number is the strongest type here), then the count and the review queue.
struct ScanTrayContent: View {
    let model: ScanViewModel
    let onOpenReview: () -> Void
    let onOpenCollections: () -> Void
    let onOpenSet: (String) -> Void
    let onOpenCard: (RefCard) -> Void
    let onChangeVariant: (LastScan.Added) -> Void
    let onChooseTarget: () -> Void
    let onOpenReceipt: () -> Void

    var body: some View {
        let tray = model.tray
        let source = model.priceSource
        VStack(alignment: .leading, spacing: Spacing.md) {
            ScanLatest(tray: tray, introSeen: model.introSeen, onUndo: { model.undo() }, onChange: onChangeVariant, onOpenCard: onOpenCard)
            if let goal = model.firstGoal { ScanFirstGoalCard(goal: goal, onOpenCollections: onOpenCollections) }
            if let milestone = model.milestone {
                ScanMilestoneCard(milestone: milestone) { onOpenSet(milestone.set.id) }
            }
            HStack(alignment: .center, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: 0) {
                    // Both lines break only between their facts (#250).
                    JoinedText(parts: ScanLabels.sessionCount(tray), style: .titleMedium, color: Pearl.onSurfaceVariant)
                    if let value = ScanLabels.sessionValue(tray.value(source), date: tray.priceDate(source)) {
                        JoinedText(parts: value, style: .bodyMedium, color: Pearl.onSurface)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ScanReviewQueueButton(count: model.reviewCount, enabled: model.services.reviewQueue != nil, onOpen: onOpenReview)
            }
            ScanTargetChip(target: model.target?.name, enabled: model.services.collections != nil, onClick: onChooseTarget)
            // The session receipt (#163), once something was added.
            if tray.added > 0 {
                TextAction(ScanLabels.string("scan_receipt_open"), alignToText: true, action: onOpenReceipt)
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The newest decision of this session: thumbnail, collector number, name, what happened, and for an added card the
/// finish, edition and condition it was saved with, marked as defaults or as the user's choice. Undo takes back this
/// decision and then shows the one before it; with nothing left, Undo is off. A tap on an added card opens it.
struct ScanLatest: View {
    let tray: ScanTray
    let introSeen: Bool
    let onUndo: () -> Void
    let onChange: (LastScan.Added) -> Void
    let onOpenCard: (RefCard) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let failed = tray.failed {
                StatusNotice(ScanLabels.string("scan_save_failed", ScanLabels.cardTitle(failed)), tone: .error)
            }
            if let removed = tray.removed {
                Text(ScanLabels.string("scan_removed", ScanLabels.cardTitle(removed)))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
            if let last = tray.latest {
                latest(last)
            } else {
                // The long explanation only until the first scan ever (#162).
                let key = tray.removed != nil ? "scan_tray_nothing_left" : introSeen ? "scan_tray_ready" : "scan_tray_empty"
                Text(ScanLabels.string(key))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .frame(maxWidth: .infinity, minHeight: 72 - 2 * Spacing.md, alignment: .leading)
                    .padding(Spacing.md)
                    // The same container as notices elsewhere; the lower one nearly vanished on the dark tray (#218).
                    .background(Pearl.surfaceContainer, in: RoundedRectangle.pearl(PearlShapes.large))
            }
        }
    }

    @ViewBuilder
    private func latest(_ last: LastScan) -> some View {
        let card = last.card
        let row = HStack(alignment: .top, spacing: Spacing.md) {
            CardImage(url: cardImageUrl(card.imageUrl, quality: .low).flatMap { URL(string: $0) },
                      localId: card.localId, printedTotal: card.official)
                .frame(width: 48)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                CollectorNumber(localId: card.localId, printedTotal: card.official, style: .headlineMedium)
                Text(card.name)
                    .pearlText(.titleSmall)
                    .foregroundStyle(Pearl.onSurface)
                    .lineLimit(1)
                Text(detail(last))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                if let added = last.asAdded {
                    Text(variantSummary(added.variant))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurface)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 72 - 2 * Spacing.md, alignment: .leading)
        .padding(Spacing.md)
        .background(Pearl.surfaceContainer, in: RoundedRectangle.pearl(PearlShapes.large))
        .accessibilityElement(children: .combine)

        if let added = last.asAdded {
            Button { onOpenCard(added.card) } label: { row.focusRing(RoundedRectangle.pearl(PearlShapes.large)) }
                .buttonStyle(PearlPlainButtonStyle())
                .focusEffectDisabled()
                .accessibilityHint(Text(ScanLabels.cardTitle(added.card)))
        } else {
            row
        }
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if let added = last.asAdded {
                TextAction(
                    ScanLabels.string("scan_variant_change"),
                    accessibilityLabel: ScanLabels.string("scan_variant_change_description", ScanLabels.cardTitle(added.card))
                ) { onChange(added) }
            }
            TextAction(
                ScanLabels.string("scan_undo"),
                enabled: tray.canUndo,
                accessibilityLabel: ScanLabels.string(
                    last.asAdded != nil ? "scan_undo_description" : "scan_undo_queued_description", ScanLabels.cardTitle(card)
                ),
                action: onUndo
            )
        }
    }

    private func detail(_ last: LastScan) -> String {
        switch last {
        case let .added(added):
            ScanLabels.string("scan_added", added.card.setName, ScanLabels.languageName(added.card.lang))
        case let .queued(queued):
            ScanLabels.string("scan_queued", ScanLabels.string(ScanLabels.reasonKey(queued.reason)))
        }
    }

    private func variantSummary(_ v: CopyVariant) -> String {
        ScanLabels.string(
            v.chosen ? "scan_variant_chosen" : "scan_variant_default",
            ScanLabels.string(ScanLabels.finishKey(v.finish)),
            ScanLabels.string(ScanLabels.editionKey(v.edition)),
            ScanLabels.string(ScanLabels.conditionKey(v.condition))
        )
    }
}

/// A thin Pearl progress bar (Material's linear indicator as the Scan screen uses it), drawn in SwiftUI so it also
/// renders in screenshots.
struct ScanProgressBar: View {
    let fraction: Double
    var track: Color = Pearl.surfaceContainerHighest

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(Pearl.primary).frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 4)
    }
}

/// The first-run goal (#174): "First goal: 3 of 10 cards" with a thin bar while it runs, then what the first cards are
/// worth and the way to see them. Calm like the rest of the tray (ADR 0014): no confetti, the number is the reward.
struct ScanFirstGoalCard: View {
    let goal: FirstGoal.State
    let onOpenCollections: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            switch goal {
            case let .progress(cards):
                Text(ScanLabels.string("first_goal_progress", cards, FirstGoal.target))
                    .pearlText(.titleSmall)
                    .foregroundStyle(Pearl.onSurface)
                Text(ScanLabels.string("first_goal_hint"))
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                ScanProgressBar(fraction: Double(cards) / Double(FirstGoal.target), track: Pearl.surface)
                    .padding(.top, Spacing.xxs)
                    .accessibilityHidden(true)
            case let .reached(value):
                Text(ScanLabels.string("first_goal_reached", FirstGoal.target))
                    .pearlText(.titleSmall)
                    .foregroundStyle(Pearl.onSurface)
                Text(value.pricedCopies > 0
                     ? ScanLabels.string("first_goal_value", Money.format(value.amountMinor, currency: value.currency, locale: UiLocale.current))
                     : ScanLabels.string("first_goal_no_price"))
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurface)
                TextAction(ScanLabels.string("first_goal_open"), alignToText: true, action: onOpenCollections)
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pearl.secondaryContainer, in: RoundedRectangle.pearl(PearlShapes.medium))
        .accessibilityElement(children: .contain)
    }
}

/// A set milestone this session reached (#169): "50 % of 151 (EN)", or "151 (EN) complete" with the certificate a tap
/// away on the set screen. Calm like the first goal: a tinted card and a haptic, no confetti.
struct ScanMilestoneCard: View {
    let milestone: Milestone
    let onOpenSet: () -> Void

    var body: some View {
        let label = ScanLabels.milestoneSetLabel(milestone)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(milestone.complete
                 ? ScanLabels.string("milestone_complete", label)
                 : ScanLabels.string("milestone_reached", milestone.level, label))
                .pearlText(.titleSmall)
                .foregroundStyle(Pearl.onSurface)
            Text(ScanLabels.string("set_share_progress", milestone.progress.base, milestone.progress.printedTotal))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
            TextAction(ScanLabels.string(milestone.complete ? "milestone_certificate" : "milestone_open_set"),
                       alignToText: true, action: onOpenSet)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pearl.secondaryContainer, in: RoundedRectangle.pearl(PearlShapes.medium))
        .accessibilityElement(children: .contain)
    }
}

/// The review queue's entry: tonal with a count badge while scans wait, quiet when the queue is empty.
struct ScanReviewQueueButton: View {
    let count: Int
    var enabled = true
    let onOpen: () -> Void

    var body: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        let waiting = count > 0
        Button(action: onOpen) {
            HStack(spacing: Spacing.sm) {
                Text(ScanLabels.string(waiting ? "scan_review" : "scan_nothing_to_review"))
                    .pearlText(.labelLarge)
                    .lineLimit(1)
                if waiting { CountBadge(count) }
            }
            .foregroundStyle(waiting ? Pearl.primary : Pearl.onSurfaceVariant)
            .padding(.leading, Spacing.lg)
            .padding(.trailing, waiting ? Spacing.md : Spacing.lg)
            .frame(minHeight: Spacing.touchTarget)
            .background(waiting ? Pearl.secondaryContainer : Color.clear, in: shape)
            .overlay(shape.strokeBorder(waiting ? Pearl.primary : Pearl.outline, lineWidth: 1))
            .contentShape(shape)
            .focusRing(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
        .accessibilityLabel(waiting ? ScanLabels.plural("scan_review_description", count) : ScanLabels.string("scan_review_empty_description"))
        .accessibilityIdentifier("scan.review")
    }
}

/// "Scanning into: All cards" (#139): where the next scans go, and the way to change it. A quiet outlined control like
/// the empty review button; the chosen collection's name is the one thing that stands out.
struct ScanTargetChip: View {
    let target: String?
    var enabled = true
    let onClick: () -> Void

    var body: some View {
        let name = target ?? ScanLabels.string("collections_all_cards")
        let shape = RoundedRectangle.pearl(PearlShapes.medium)
        Button(action: onClick) {
            HStack(spacing: Spacing.xs) {
                Text(ScanLabels.string("scan_target_label"))
                    .pearlText(.labelLarge)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                Text(name)
                    .pearlText(.labelLarge)
                    .foregroundStyle(target != nil ? Pearl.primary : Pearl.onSurface)
                    .lineLimit(1)
                    .truncationMode(.tail)
                PearlIconView(.chevronRight, size: 18)
                    .foregroundStyle(Pearl.onSurfaceVariant)
            }
            .padding(.leading, Spacing.md)
            .padding(.trailing, Spacing.sm)
            .frame(minHeight: Spacing.touchTarget)
            .overlay(shape.strokeBorder(target != nil ? Pearl.primary : Pearl.outline, lineWidth: 1))
            .contentShape(shape)
            .focusRing(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
        .accessibilityLabel(ScanLabels.string("scan_target_description", name))
    }
}
