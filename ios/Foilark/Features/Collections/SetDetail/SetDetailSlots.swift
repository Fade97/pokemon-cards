// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

// The slots of the set grid and the bar for a missing one: `CompactSlot`, `CardSlot`, `MissingSlotBar` and `PulseOnce`
// of `SetDetailScreen.kt`.

/// The outline of a slot: the selected one in ink, a missing one hollow, an owned one none (shape, not tint, carries it).
private struct SetDetailSlotOutline {
    let color: Color
    let width: CGFloat

    static func of(selected: Bool, owned: Bool) -> SetDetailSlotOutline? {
        if selected { return SetDetailSlotOutline(color: Pearl.onSurface, width: 2) }
        if owned { return nil }
        return SetDetailSlotOutline(color: Pearl.missingSlotOutline, width: 1.5)
    }
}

/// A slot's press feedback: Material's 12 % state layer, and the focus ring.
private struct SetDetailSlotButtonStyle<S: InsettableShape>: ButtonStyle {
    let shape: S

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(shape.fill(Pearl.onSurface.opacity(configuration.isPressed ? 0.12 : 0)))
            .contentShape(shape)
            .focusRing(shape)
    }
}

/// A numbered checklist slot (ADR 0014): owned is solid sea-glass with a white number, missing is hollow with an
/// outline and a muted number, so shape carries the meaning and not a tint. The selected missing slot (the one in the
/// bar below) gets a thicker ink outline. VoiceOver reads "006 Bulbasaur, owned".
struct SetDetailCompactSlot: View {
    let slot: SetSlot
    let printedTotal: Int
    let selected: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 13

    /// The smallest a long collector number shrinks to, in points so a large text setting cannot undo it.
    private static let minimumNumberSize: CGFloat = 9

    var body: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.extraSmall)
        let border = SetDetailSlotOutline.of(selected: selected, owned: slot.owned)
        Button(action: action) {
            Color.clear
                .aspectRatio(1.15, contentMode: .fit)
                .frame(minHeight: Spacing.touchTarget)
                .overlay {
                    // Long numbers (TG05, SWSH001) shrink to fit the slot at large text instead of being cut off (#250);
                    // "006" keeps its size.
                    Text(padCollectorNumber(slot.localId, printedTotal))
                        .pearlText(PearlTextStyle.labelMedium.withWeight(600).tabularFigures)
                        .foregroundStyle(slot.owned ? Pearl.onOwnedSlot : Pearl.onMissingSlot)
                        .lineLimit(1)
                        .minimumScaleFactor(min(1, Self.minimumNumberSize / size))
                        .padding(.horizontal, Spacing.xxs)
                }
                .background(slot.owned ? Pearl.ownedSlot : Color.clear, in: shape)
                .overlay {
                    if let border { shape.strokeBorder(border.color, lineWidth: border.width) }
                }
        }
        .buttonStyle(SetDetailSlotButtonStyle(shape: shape))
        .focusEffectDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SetDetailLabels.slotDescription(slot, printedTotal: printedTotal))
        .accessibilityHint(slot.owned ? "" : String(localized: "collections_missing_slot_open"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A slot in the Cards view: owned cards in full colour, missing ones grey and faded with the hollow slot outline and
/// the word "Missing" on a line under the number. Without art (none on the CDN, or offline before the first load) the
/// numbered placeholder shows.
struct SetDetailCardSlot: View {
    let slot: SetSlot
    let printedTotal: Int
    let photos: OwnPhotos
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.small)
        let outline = SetDetailSlotOutline.of(selected: selected, owned: slot.owned)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                CardImage(
                    source: photos.source(imageBase: slot.card?.imageUrl, copies: slot.copyUuids, quality: .low),
                    localId: slot.localId,
                    printedTotal: printedTotal,
                    missing: !slot.owned
                )
                .overlay {
                    if let outline { shape.strokeBorder(outline.color, lineWidth: outline.width) }
                }
                Text(padCollectorNumber(slot.localId, printedTotal))
                    .pearlText(PearlTextStyle.labelSmall.tabularFigures)
                    .foregroundStyle(slot.owned ? Pearl.onSurface : Pearl.onSurfaceVariant)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.top, Spacing.xs)
                // "Missing" on its own line: next to the number it was cut to "Miss…" at 1.3x text size (#101).
                if !slot.owned {
                    Text(String(localized: "collections_slot_missing"))
                        .pearlText(.labelSmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SetDetailSlotButtonStyle(shape: shape))
        .focusEffectDisabled()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SetDetailLabels.slotDescription(slot, printedTotal: printedTotal))
        .accessibilityHint(slot.owned ? "" : String(localized: "collections_missing_slot_open"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// `content` springs from small to full size once when `pulse` is true on its first showing; else it just shows (#169).
struct SetDetailPulseOnce<Content: View>: View {
    private let content: Content
    @State private var scale: CGFloat

    /// Scale a newly filled slot starts from before it springs to full size.
    private static var pulseFrom: CGFloat { 0.7 }

    init(pulse: Bool, @ViewBuilder content: () -> Content) {
        self.content = content()
        _scale = State(initialValue: pulse ? Self.pulseFrom : 1)
    }

    var body: some View {
        content
            .scaleEffect(scale)
            .task {
                guard scale != 1 else { return }
                // Compose `spring(dampingRatio = 0.45, stiffness = StiffnessLow)`.
                withAnimation(.spring(response: 0.44, dampingFraction: 0.45)) { scale = 1 }
            }
    }
}

/// The number over its total, then the card's name: "006/165  Charizard ex". One text, so it wraps as one.
private struct SetDetailSlotTitle: View {
    let slot: SetSlot
    let printedTotal: Int
    @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 14
    /// Bold Text, as `pearlText` applies it (review d5b).
    @Environment(\.legibilityWeight) private var legibilityWeight

    var body: some View {
        let style = PearlTextStyle.titleSmall.tabularFigures
        let total = printedTotal > 0 ? printedTotal : nil
        let bold = legibilityWeight == .bold
        let font = style.font(scaledSize: size, bold: bold)
        let number = Text(padCollectorNumber(slot.localId, total)).font(font).foregroundStyle(Pearl.onSurface)
        var line = number
        if let total {
            line = line + Text("/" + padCollectorNumber(String(total), total))
                .font(style.withWeight(500).font(scaledSize: size, bold: bold))
                .foregroundStyle(Pearl.onSurfaceVariant)
        }
        if let name = slot.card?.name {
            line = line + Text("  " + name).font(font).foregroundStyle(Pearl.onSurface)
        }
        return line
            .tracking(style.tracking * size)
            .lineLimit(2)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The bar for a missing slot: its number and name, why it is missing, and Open card when the card is installed.
struct SetDetailMissingBar: View {
    let slot: SetSlot
    let printedTotal: Int
    let onOpen: (() -> Void)?
    let onClose: () -> Void

    var body: some View {
        let reason = SetDetailLabels.missingReason(slot)
        VStack(spacing: 0) {
            Rectangle().fill(Pearl.outlineVariant).frame(height: 1)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    SetDetailSlotTitle(slot: slot, printedTotal: printedTotal)
                    Text(reason)
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Announced when it opens, so a VoiceOver user hears which card it is and that "Open card" is here (#218).
                .accessibilityElement(children: .combine)
                if let onOpen {
                    TextAction(String(localized: "collections_open_card"), action: onOpen)
                }
                PearlIconButton(.close, label: String(localized: "collections_slot_close"), action: onClose)
            }
            .padding(.leading, Spacing.gutter)
            .padding(.trailing, Spacing.xs)
            .padding(.vertical, Spacing.sm)
        }
        .frame(maxWidth: .infinity)
        .background(Pearl.surfaceContainer)
        .shadow(color: .black.opacity(0.14), radius: 4, y: -1)
        .accessibilityElement(children: .contain)
        .onAppear { announce(reason) }
        .onChange(of: slot.localId) { announce(reason) }
    }

    private func announce(_ reason: String) {
        let name = [padCollectorNumber(slot.localId, printedTotal), slot.card?.name].compactMap { $0 }.joined(separator: " ")
        AccessibilityNotification.Announcement("\(name), \(reason)").post()
    }
}

/// A milestone of this set (#169) reached since it was last celebrated: "50 % of 151 (EN)", or "151 (EN) complete"
/// with Share certificate. Shown once; OK puts it away.
struct SetDetailMilestoneBanner: View {
    let milestone: Milestone
    /// Nil without a share entry point: the certificate is not offered then.
    let onShare: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        let title = SetDetailLabels.milestoneTitle(milestone)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .pearlText(.titleSmall)
                .foregroundStyle(Pearl.onSurface)
            HStack(spacing: Spacing.md) {
                if milestone.complete, let onShare {
                    TextAction(String(localized: "milestone_share_certificate"), action: onShare)
                }
                TextAction(String(localized: "milestone_dismiss"), action: onDismiss)
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Pearl.secondaryContainer, in: RoundedRectangle.pearl(PearlShapes.medium))
        .padding(.top, Spacing.sm)
        .accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement(title).post() }
    }
}
