// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// The Pearl component gallery (#96, `DesignGallery.kt`): every shared piece in the current theme, for checking light,
/// dark and large text on a device. Sample content, no app data. `scrollable: false` lays the content out at its full
/// height without a scroll view, for the screenshot test.
struct DesignGalleryView: View {
    var onBack: () -> Void = {}
    var scrollable = true

    var body: some View {
        DetailScaffold(title: String(localized: "gallery_title"), onBack: onBack) {
            if scrollable {
                PearlScrollView { DesignGalleryContent() }
            } else {
                DesignGalleryContent()
            }
        }
    }
}

/// The scrolling body of the gallery.
struct DesignGalleryContent: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LumifoilWordmark()
            Text(String(localized: "gallery_note"))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .padding(.top, Spacing.sm)
            SectionHeader(String(localized: "gallery_cover"))
            GallerySampleCover()
            SectionHeader(String(localized: "gallery_type"))
            GalleryTypeSamples()
            SectionHeader(String(localized: "gallery_controls"))
            GalleryControls()
            SectionHeader(String(localized: "gallery_states"), trailing: String(localized: "gallery_section_trailing"))
            GalleryStates()
            SectionHeader(String(localized: "gallery_icons"))
            GalleryIcons()
            SectionHeader(String(localized: "gallery_colors"))
            GallerySwatches()
            Spacer().frame(height: Spacing.xl)
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func progressText(_ owned: Int, _ total: Int) -> String {
    String(format: String(localized: "gallery_cover_progress"), owned, total)
}

private struct GallerySampleCover: View {
    var body: some View {
        FoilCover(onClickLabel: String(localized: "gallery_cover_open"), action: {}) {
            Text(String(localized: "gallery_cover_series"))
                .pearlText(.labelSmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
            Text(String(localized: "gallery_cover_set"))
                .pearlText(.displaySmall)
            HStack(spacing: Spacing.sm) {
                ForEach(["181", "199", "173"], id: \.self) { number in
                    CardPlaceholder(localId: number, printedTotal: 165)
                        .frame(width: 72)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
            HStack {
                Text(progressText(87, 165))
                    .pearlText(.labelSmall)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "684,20 €")
                    .pearlText(.labelLarge)
            }
            CompletionBar(owned: 87, total: 165)
                .padding(.top, Spacing.md)
        }
    }
}

private struct GalleryTypeSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectorNumber(localId: "6", printedTotal: 165)
            Text(verbatim: "2.846,50 €").pearlText(.displayMedium)
            Text(String(localized: "gallery_cover_set")).pearlText(.headlineLarge)
            Text(String(localized: "gallery_cover_set")).pearlText(.titleLarge)
            Text(String(localized: "gallery_info")).pearlText(.bodyMedium)
            Text(progressText(87, 165))
                .pearlText(.labelSmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
        }
        .foregroundStyle(Pearl.onSurface)
    }
}

private struct GalleryControls: View {
    @State private var finish = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            PrimaryButton(String(localized: "gallery_primary"), icon: .add, fillWidth: true) {}
            SecondaryButton(String(localized: "gallery_secondary"), fillWidth: true) {}
            FlowLayout(spacing: Spacing.sm, lineSpacing: Spacing.sm) {
                TextAction(String(localized: "gallery_text_action")) {}
                ScanShortcut {}
                BackButton {}
            }
            FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
                ForEach(Array(["gallery_chip_normal", "gallery_chip_holo", "gallery_chip_reverse"].enumerated()), id: \.offset) { index, key in
                    ChoiceChip(NSLocalizedString(key, comment: ""), selected: finish == index) { finish = index }
                }
            }
        }
    }
}

private struct GalleryStates: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            PrimaryButton(String(localized: "gallery_disabled"), enabled: false, fillWidth: true) {}
            SecondaryButton(String(localized: "gallery_disabled"), enabled: false, fillWidth: true) {}
            GalleryErrorField(label: String(localized: "gallery_field_label"), error: String(localized: "gallery_field_error"))
            StatusNotice(String(localized: "gallery_info"))
            StatusNotice(String(localized: "gallery_warning"), tone: .warning)
            StatusNotice(String(localized: "gallery_error"), tone: .error, actionLabel: String(localized: "gallery_retry"))
            HStack(spacing: Spacing.sm) {
                GallerySlot(number: "001", owned: true)
                GallerySlot(number: "002", owned: false)
                GallerySlot(number: "003", owned: true)
                Spacer().frame(width: Spacing.sm)
                CountBadge(2)
            }
            DataRow(label: String(localized: "gallery_data_label"), value: "2")
        }
    }
}

/// An outlined text field in its error state (Material's `OutlinedTextField`, 56 pt high, label inside while empty).
private struct GalleryErrorField: View {
    let label: String
    let error: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(label)
                .pearlText(.bodyLarge)
                .foregroundStyle(Pearl.error)
                .padding(.horizontal, Spacing.lg)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .overlay(RoundedRectangle.pearl(PearlShapes.extraSmall).strokeBorder(Pearl.error, lineWidth: 1))
            Text(error)
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.error)
                .padding(.horizontal, Spacing.lg)
        }
    }
}

/// Owned and missing slot, as #97 draws the checklist: solid sea-glass or a hollow outline, number in both.
private struct GallerySlot: View {
    let number: String
    let owned: Bool

    var body: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.extraSmall)
        Text(number)
            .pearlText(PearlTextStyle.labelSmall.tabularFigures)
            .foregroundStyle(owned ? Pearl.onOwnedSlot : Pearl.onMissingSlot)
            .frame(width: 44, height: 36)
            .background {
                if owned {
                    shape.fill(Pearl.ownedSlot)
                } else {
                    shape.strokeBorder(Pearl.missingSlotOutline, lineWidth: 1)
                }
            }
    }
}

/// The whole Pearl outline icon set: 24 pt grid, 1.7 stroke. Screens pick from these, not from other icon sets.
private struct GalleryIcons: View {
    private let icons: [PearlIcon] = [
        .navScan, .navCollections, .navSearch, .navSettings,
        .add, .remove, .close, .arrowBack,
        .chevronRight, .check, .undo, .pause,
        .play, .onDevice, .foilarkMark,
    ]

    var body: some View {
        FlowLayout(spacing: Spacing.md, lineSpacing: Spacing.md) {
            ForEach(icons, id: \.self) { icon in
                PearlIconView(icon).foregroundStyle(Pearl.onSurface)
            }
        }
    }
}

private struct GallerySwatches: View {
    private struct Role {
        let name: String
        let color: Color
    }

    private let roles: [Role] = [
        Role(name: "background", color: Pearl.background),
        Role(name: "surfaceContainer", color: Pearl.surfaceContainer),
        Role(name: "onSurface", color: Pearl.onSurface),
        Role(name: "onSurfaceVariant", color: Pearl.onSurfaceVariant),
        Role(name: "outline", color: Pearl.outline),
        Role(name: "outlineVariant", color: Pearl.outlineVariant),
        Role(name: "primary", color: Pearl.primary),
        Role(name: "secondaryContainer", color: Pearl.secondaryContainer),
        Role(name: "tertiaryContainer", color: Pearl.tertiaryContainer),
        Role(name: "error", color: Pearl.error),
        Role(name: "positive", color: Pearl.positive),
        Role(name: "focusRing", color: Pearl.focusRing),
    ]

    var body: some View {
        FlowLayout(spacing: Spacing.sm, lineSpacing: Spacing.sm) {
            ForEach(roles, id: \.name) { role in
                VStack(alignment: .leading, spacing: 0) {
                    RoundedRectangle.pearl(PearlShapes.small)
                        .fill(role.color)
                        .overlay(RoundedRectangle.pearl(PearlShapes.small).strokeBorder(Pearl.outlineVariant, lineWidth: 1))
                        .frame(height: 32)
                    Text(role.name)
                        .pearlText(.labelSmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .lineLimit(1)
                }
                .frame(width: 96)
            }
        }
    }
}

#Preview("Pearl light") {
    DesignGalleryView()
        .environment(\.colorScheme, .light)
}

#Preview("Pearl dark") {
    DesignGalleryView()
        .environment(\.colorScheme, .dark)
}
