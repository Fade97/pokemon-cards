// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// How binder names are compared: two that differ only in case or outer spaces read as the same binder (#221).
func binderNameKey(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

/// What the cover picker of the rename sheet offers (#172): Automatic (the most valuable card, which follows the binder
/// as it changes), then one card per print in the binder.
struct CollectionCoverChoices {
    /// The card Automatic shows now; nil for no card.
    var automatic: CopyWithCard?
    /// One copy per print in the binder.
    var choices: [CopyWithCard]
    /// The uuid of the copy the user picked, if it is still in the binder; nil is Automatic.
    var selectedUuid: String?
    var photos: OwnPhotos

    init(automatic: CopyWithCard?, choices: [CopyWithCard], selectedUuid: String? = nil, photos: OwnPhotos = OwnPhotos()) {
        self.automatic = automatic
        self.choices = choices
        self.selectedUuid = selectedUuid
        self.photos = photos
    }
}

/// The checks of the collection sheet, without the view: what Save needs and what it hands over.
struct CollectionDraft: Equatable {
    var name: String
    var description: String
    var coverUuid: String?
    /// `binderNameKey`s of the other binders: a name already taken can't be saved (#221).
    var takenNames: Set<String> = []
    /// The copies the cover may be (`coverChoices`): a stale pick saves as Automatic.
    var coverChoiceUuids: Set<String> = []

    var taken: Bool { takenNames.contains(binderNameKey(name)) }

    /// Create stays disabled until there is a name, as in the mockup; a taken name can't be saved either.
    var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !taken }

    /// The cover that is stored: the pick only while it is still a choice.
    var savedCoverUuid: String? { coverUuid.flatMap { coverChoiceUuids.contains($0) ? $0 : nil } }

    /// A blank description is none.
    var savedDescription: String? {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var savedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Creates a custom collection, renames one, or picks the collections a card goes into. Pearl sheet (22 pt top
/// corners, one solid button). Port of android `ui/collections/CollectionSheet.kt`; the add-to picker is the copy
/// sheet's "Collection" row as a sheet of its own, for screens that add a card without opening a copy (iOS has no
/// Android counterpart for it).
struct CollectionSheet: View {
    enum Mode {
        /// A new custom collection; Create stays disabled until there is a name.
        case create
        /// Edits `collection`; with `cover` (a binder with cards) it also picks the binder's cover (#172).
        case rename(CollectionEntity, cover: CollectionCoverChoices? = nil)
        /// Picks the custom collections a card goes into besides All Cards; none selected means All Cards only.
        case addTo(collections: [CollectionSummary], selected: Set<Int64>)
    }

    private let mode: Mode
    private let onDismiss: () -> Void
    private let onSave: (_ name: String, _ description: String?, _ coverCopyUuid: String?) -> Void
    private let onDelete: (() -> Void)?
    private let onPick: (Set<Int64>) -> Void
    private let takenNames: Set<String>

    @State private var draft: CollectionDraft
    @State private var picked: Set<Int64>
    @State private var confirmingDelete = false
    @Environment(\.sheetSnapshot) private var snapshot

    /// `takenNames` are the `binderNameKey`s of the other binders. `onSave` gets the trimmed name, the description (nil
    /// when blank) and the picked cover's copy uuid (nil for the automatic cover). `onDelete` is offered only when
    /// renaming. `onPick` gets the chosen collection ids of `.addTo`.
    @MainActor
    init(
        mode: Mode,
        takenNames: Set<String> = [],
        onDismiss: @escaping () -> Void = {},
        onSave: @escaping (_ name: String, _ description: String?, _ coverCopyUuid: String?) -> Void = { _, _, _ in },
        onDelete: (() -> Void)? = nil,
        onPick: @escaping (Set<Int64>) -> Void = { _ in }
    ) {
        self.mode = mode
        self.takenNames = takenNames
        self.onDismiss = onDismiss
        self.onSave = onSave
        self.onDelete = onDelete
        self.onPick = onPick
        switch mode {
        case .create:
            _draft = State(initialValue: CollectionDraft(name: "", description: "", takenNames: takenNames))
            _picked = State(initialValue: [])
        case let .rename(collection, cover):
            _draft = State(initialValue: CollectionDraft(
                name: collection.name, description: collection.description ?? "",
                coverUuid: cover?.selectedUuid, takenNames: takenNames,
                coverChoiceUuids: Set(cover?.choices.map(\.copy.uuid) ?? [])
            ))
            _picked = State(initialValue: [])
        case let .addTo(_, selected):
            _draft = State(initialValue: CollectionDraft(name: "", description: ""))
            _picked = State(initialValue: selected)
        }
    }

    var body: some View {
        SheetScroll {
            VStack(alignment: .leading, spacing: 0) {
                switch mode {
                case .addTo(let collections, _): addTo(collections)
                case .create: form(cover: nil, deletable: false)
                case .rename(_, let cover): form(cover: cover, deletable: onDelete != nil)
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.top, snapshot ? 0 : SheetTopInset)
            .reportsSheetHeight()
        }
        .pearlSheet()
        .confirmationDialog(
            Text("collection_delete_confirm_title"), isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("collection_delete", role: .destructive) { onDelete?() }
        } message: {
            Text("collection_delete_hint")
        }
    }

    // MARK: Create and rename

    private var isCreate: Bool {
        if case .create = mode { return true }
        return false
    }

    @ViewBuilder
    private func form(cover: CollectionCoverChoices?, deletable: Bool) -> some View {
        SheetTitle(NSLocalizedString(isCreate ? "collection_new_title" : "collection_edit_title", comment: ""))
        Text("collection_new_hint")
            .pearlText(.bodyMedium)
            .foregroundStyle(Pearl.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.lg)
        SheetTextField(
            String(localized: "collection_name"),
            text: $draft.name,
            placeholder: String(localized: "collection_name_placeholder"),
            error: draft.taken,
            supportingText: draft.taken ? String(localized: "collection_name_taken") : nil,
            capitalization: .sentences
        )
        SheetTextField(
            String(localized: "collection_description"),
            text: $draft.description,
            capitalization: .sentences,
            minLines: 2
        )
        .padding(.top, Spacing.md)
        if let cover, !cover.choices.isEmpty {
            CoverPicker(
                automatic: cover.automatic, choices: cover.choices, selectedUuid: draft.coverUuid, photos: cover.photos
            ) { draft.coverUuid = $0 }
                .padding(.top, Spacing.lg)
        }
        if deletable {
            TextAction(String(localized: "collection_delete"), destructive: true) { confirmingDelete = true }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Spacing.sm)
            Text("collection_delete_hint")
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.md)
        }
        buttons(
            confirm: NSLocalizedString(isCreate ? "collection_create" : "collection_save", comment: ""),
            enabled: draft.canSave
        ) { onSave(draft.savedName, draft.savedDescription, draft.savedCoverUuid) }
    }

    // MARK: Add to

    @ViewBuilder
    private func addTo(_ collections: [CollectionSummary]) -> some View {
        SheetTitle(String(localized: "collection_add_to_title"))
        SheetChipFlow {
            ChoiceChip(String(localized: "collections_only_all_cards"), selected: picked.isEmpty) { picked = [] }
            ForEach(collections, id: \.id) { collection in
                ChoiceChip(collection.name, selected: picked.contains(collection.id)) {
                    if picked.contains(collection.id) { picked.remove(collection.id) } else { picked.insert(collection.id) }
                }
            }
        }
        .padding(.top, Spacing.sm)
        buttons(confirm: String(localized: "ok"), enabled: true) { onPick(picked) }
    }

    // MARK: Buttons

    /// Cancel and the one solid button; they stack at large text sizes, where side by side would squeeze the label.
    private func buttons(confirm: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) {
                SecondaryButton(String(localized: "cancel"), action: onDismiss)
                PrimaryButton(confirm, enabled: enabled, fillWidth: true, action: action)
            }
            VStack(spacing: Spacing.sm) {
                PrimaryButton(confirm, enabled: enabled, fillWidth: true, action: action)
                SecondaryButton(String(localized: "cancel"), fillWidth: true, action: onDismiss)
            }
        }
        .padding(.vertical, Spacing.lg)
    }
}

// MARK: - Cover picker

/// The label of a cover for VoiceOver and the picker: "006/165 Charizard ex".
func coverLabel(_ cover: CopyWithCard) -> String {
    let number = padCollectorNumber(cover.card.localId, cover.set.printedTotal)
        + (cover.set.printedTotal > 0 ? "/\(cover.set.printedTotal)" : "")
    return [number, cover.card.name.isEmpty ? nil : cover.card.name].compactMap { $0 }.joined(separator: " ")
}

/// The cover picker of the edit sheet (#172): Automatic first, then one card per print in the binder. A radio group for
/// VoiceOver; `selectedUuid` nil is Automatic.
struct CoverPicker: View {
    let automatic: CopyWithCard?
    let choices: [CopyWithCard]
    let selectedUuid: String?
    let photos: OwnPhotos
    let onSelect: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("collection_cover")
                .pearlText(.titleSmall)
                .foregroundStyle(Pearl.onSurface)
            Text("collection_cover_hint")
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .padding(.top, Spacing.xxs)
            Group {
                // `ImageRenderer` draws no scroll views: a screenshot gets the row as it is.
                if snapshot { FlowLayout(spacing: Spacing.sm, lineSpacing: Spacing.sm) { rowContent } } else { ScrollView(.horizontal, showsIndicators: false) { row } }
            }
            .padding(.top, Spacing.sm - Spacing.xs)
        }
        .accessibilityElement(children: .contain)
    }

    @Environment(\.sheetSnapshot) private var snapshot

    private var row: some View {
        HStack(alignment: .top, spacing: Spacing.sm) { rowContent }
            .padding(.vertical, Spacing.xs)
    }

    @ViewBuilder
    private var rowContent: some View {
        CoverChoice(
            cover: automatic,
            label: String(localized: "collection_cover_automatic"),
            description: String(
                format: NSLocalizedString("collection_cover_automatic_description", comment: ""),
                automatic.map(coverLabel) ?? ""
            ),
            selected: selectedUuid == nil, photos: photos
        ) { onSelect(nil) }
        ForEach(choices, id: \.copy.uuid) { choice in
            CoverChoice(
                cover: choice,
                label: padCollectorNumber(choice.card.localId, choice.set.printedTotal),
                description: coverLabel(choice),
                selected: selectedUuid == choice.copy.uuid, photos: photos
            ) { onSelect(choice.copy.uuid) }
        }
    }
}

/// Width of one choice of the cover picker.
private let coverChoiceWidth: CGFloat = 64

/// One choice: the card with a 2 pt sea-glass outline when selected, and a short label under it.
private struct CoverChoice: View {
    let cover: CopyWithCard?
    let label: String
    let description: String
    let selected: Bool
    let photos: OwnPhotos
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle.pearl(PearlShapes.small)
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                thumb
                    .frame(width: coverChoiceWidth)
                    .overlay { if selected { shape.strokeBorder(Pearl.primary, lineWidth: 2) } }
                Text(label)
                    .pearlText(PearlTextStyle.labelSmall.tabularFigures)
                    .foregroundStyle(selected ? Pearl.primary : Pearl.onSurfaceVariant)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityHidden(true)
            }
            .frame(width: coverChoiceWidth)
            .contentShape(Rectangle())
            .focusRing(shape)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(description)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var thumb: some View {
        if let cover {
            CardImage(
                source: photos.source(imageBase: cover.card.imageUrl, copies: [cover.copy.uuid], quality: .low),
                localId: cover.card.localId, printedTotal: cover.set.printedTotal
            )
        } else {
            // No card yet: the hollow card, Pearl's shape for "not owned" (ADR 0014).
            let shape = RoundedRectangle.pearl(PearlShapes.small)
            shape.strokeBorder(Pearl.missingSlotOutline, lineWidth: 1.5)
                .aspectRatio(cardAspect, contentMode: .fit)
                .overlay {
                    PearlIconView(.navCollections, size: 18).foregroundStyle(Pearl.onSurfaceVariant)
                }
        }
    }
}
