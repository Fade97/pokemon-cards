// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import PhotosUI
import SwiftUI
import UIKit

/// The copy sheet from the mockup ("Edit copy"): it edits a copy or, for a new `copy` (id 0), adds one. Turning on
/// Graded swaps the condition for grader and grade. `prints` are the languages the card can be switched to.
///
/// Port of android `ui/collections/CopySheet.kt`. Present it with `.sheet`; it sets its own detents, corners and
/// background. `onDismiss` is the Cancel button (the presenter clears its sheet state); swiping the sheet away needs no
/// call. `photo` is the own-photo row (nil: none); `onDelete` nil hides "Delete copy"; `onCreateCollection` (nil: no
/// "New collection" chip) is told the name and description typed in the collection sheet the chip opens.
struct CopySheet: View {
    private let title: String
    private let prints: [CardEntity]
    private let collections: [CollectionSummary]
    private let photo: CopyPhotoActions?
    private let onCreateCollection: ((_ name: String, _ description: String?) -> Void)?
    private let onDismiss: () -> Void
    private let onSave: @MainActor (OwnedCopyEntity, Set<Int64>) async throws -> Void
    private let onDelete: (@MainActor () async throws -> Void)?

    @State private var model: CopySheetModel
    @State private var pickingDate = false
    @State private var confirmingDelete = false
    @State private var creatingCollection = false
    /// The custom collections as they are now: the request's list, then the store's after every change, so a
    /// collection made with "New collection" shows up (and is chosen) without reopening the sheet.
    @State private var liveCollections: [CollectionSummary]?
    /// The name typed in "New collection", chosen once the store has the collection.
    @State private var pendingNewName: String?
    /// A save or delete is running: the buttons wait for it.
    @State private var writing = false
    /// The last save or delete failed: the sheet stays open and says so (review d5b).
    @State private var writeFailed = false
    @Environment(AppContainer.self) private var container: AppContainer?
    @Environment(\.sheetSnapshot) private var snapshot
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The sheet for what the card detail asks for (`CopySheetRequest`). `onDismiss` closes it after Cancel, and after
    /// Save and Delete once the request's closures have stored the change; a write that fails keeps the sheet open.
    @MainActor
    init(request: CopySheetRequest, onDismiss: @escaping () -> Void) {
        let onCreate = request.onCreateCollection
        self.init(
            model: CopySheetModel(copy: request.copy, initialCollections: request.initialCollectionIds),
            title: request.title,
            prints: request.prints,
            collections: request.collections,
            photo: request.photo,
            onDismiss: onDismiss,
            onSave: request.onSave,
            onDelete: request.onDelete,
            onCreateCollection: { name, description in MainActor.assumeIsolated { onCreate(name, description) } }
        )
    }

    /// For tests and previews: a model with its own locale and currency.
    @MainActor
    init(
        model: CopySheetModel,
        title: String = "",
        prints: [CardEntity] = [],
        collections: [CollectionSummary] = [],
        photo: CopyPhotoActions? = nil,
        onDismiss: @escaping () -> Void = {},
        onSave: @escaping @MainActor (OwnedCopyEntity, Set<Int64>) async throws -> Void = { _, _ in },
        onDelete: (@MainActor () async throws -> Void)? = nil,
        onCreateCollection: ((_ name: String, _ description: String?) -> Void)? = nil
    ) {
        self.title = title
        self.prints = prints
        self.collections = collections
        self.photo = photo
        self.onDismiss = onDismiss
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCreateCollection = onCreateCollection
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetScroll {
                column
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.top, snapshot ? 0 : SheetTopInset)
                    .reportsSheetHeight()
            }
            footer.reportsSheetHeight()
        }
        .pearlSheet()
        .sheet(isPresented: $pickingDate) {
            CopyDateSheet(initial: model.draft.purchaseDate) { date in
                model.setPurchaseDate(date)
                pickingDate = false
            }
        }
        .sheet(isPresented: $creatingCollection) {
            CollectionSheet(
                mode: .create,
                takenNames: Set(shownCollections.map { binderNameKey($0.name) }),
                onDismiss: { creatingCollection = false },
                onSave: { name, description, _ in
                    pendingNewName = name
                    onCreateCollection?(name, description)
                    creatingCollection = false
                }
            )
        }
        .confirmationDialog(
            Text("copy_delete_confirm_title"), isPresented: $confirmingDelete, titleVisibility: .visible
        ) {
            Button("copy_delete", role: .destructive) { delete() }
        } message: {
            Text("copy_delete_confirm_message")
        }
        .task { await observeCollections() }
        .onChange(of: model.changed) { _, changed in
            // Android's live region: the note appearing is read out.
            if changed { AccessibilityNotification.Announcement(String(localized: "copy_unsaved")).post() }
        }
    }

    // MARK: Fields

    private var column: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SheetTitle(NSLocalizedString(model.isNew ? "copy_add_title" : "copy_edit_title", comment: ""))
            if !title.isEmpty {
                Text(title)
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            quantity.padding(.top, Spacing.sm)
            if prints.count > 1 { language }
            finish
            edition
            graded
            if model.isGraded { gradeFields } else { condition }
            purchase.padding(.top, Spacing.sm)
            if !shownCollections.isEmpty || onCreateCollection != nil { collectionChoices }
            if let photo, !model.isNew { OwnPhotoField(copyUuid: model.draft.uuid, photo: photo) }
            if onDelete != nil {
                TextAction(String(localized: "copy_delete"), destructive: true) { confirmingDelete = true }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var quantity: some View {
        let stepper = HStack(spacing: 0) {
            StepButton(
                icon: .remove, label: String(localized: "copy_quantity_decrease"), enabled: model.canDecrement,
                action: model.decrementQuantity
            )
            Text(String(model.draft.quantity))
                .pearlText(PearlTextStyle.titleLarge.tabularFigures)
                .foregroundStyle(Pearl.onSurface)
                .padding(.horizontal, Spacing.lg)
                .accessibilityLabel(String(localized: "copy_quantity"))
                .accessibilityValue(String(model.draft.quantity))
            StepButton(
                icon: .add, label: String(localized: "copy_quantity_increase"), enabled: true,
                action: model.incrementQuantity
            )
        }
        // Label and stepper stack at large text sizes, where the label would squeeze the buttons.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                SheetFieldLabel(String(localized: "copy_quantity")).frame(maxWidth: .infinity, alignment: .leading)
                stepper
            }
            VStack(alignment: .leading, spacing: 0) {
                SheetFieldLabel(String(localized: "copy_quantity"))
                stepper
            }
        }
    }

    @ViewBuilder
    private var language: some View {
        SheetFieldLabel(String(localized: "copy_language"))
        SheetChipFlow {
            ForEach(prints, id: \.language) { print in
                ChoiceChip(CopyLabels.languageName(print.language), selected: model.draft.cardLanguage == print.language) {
                    model.setLanguage(print.language)
                }
            }
        }
    }

    @ViewBuilder
    private var finish: some View {
        SheetFieldLabel(String(localized: "copy_finish"))
        SheetChipFlow {
            ForEach(model.finishes(prints: prints), id: \.self) { finish in
                ChoiceChip(CopyLabels.finish(finish), selected: model.draft.finish == finish) { model.setFinish(finish) }
            }
        }
    }

    @ViewBuilder
    private var edition: some View {
        SheetFieldLabel(String(localized: "copy_edition"))
        SheetChipFlow {
            ForEach(Edition.allCases, id: \.self) { edition in
                ChoiceChip(CopyLabels.edition(edition), selected: model.draft.edition == edition) { model.setEdition(edition) }
            }
        }
    }

    /// The whole row toggles, so VoiceOver reads "Graded" with the switch's state as one control (#131).
    private var graded: some View {
        Button { model.setGraded(!model.isGraded) } label: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    SheetFieldLabel(String(localized: "copy_graded"))
                    Text("copy_graded_hint")
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.trailing, Spacing.md)
                PearlSwitchMark(isOn: model.isGraded)
            }
            .frame(minHeight: Spacing.touchTarget)
            .contentShape(Rectangle())
            .focusRing(RoundedRectangle.pearl(PearlShapes.medium))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .padding(.top, Spacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(model.isGraded ? Text("a11y_switch_on") : Text("a11y_switch_off"))
    }

    @ViewBuilder
    private var gradeFields: some View {
        SheetFieldLabel(String(localized: "copy_grader"))
        SheetChipFlow {
            ForEach(Grader.allCases, id: \.self) { grader in
                ChoiceChip(CopyLabels.graderName(grader), selected: model.draft.grader == grader) { model.setGrader(grader) }
            }
        }
        SheetTextField(
            String(localized: "copy_grade"),
            text: Binding(get: { model.draft.grade ?? "" }, set: { model.setGrade($0) }),
            keyboard: .decimalPad
        )
        // A fixed width up to the large sizes; the field takes the line when the text is too big for 140 pt.
        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 140, alignment: .leading)
        .padding(.top, Spacing.xs)
    }

    @ViewBuilder
    private var condition: some View {
        SheetFieldLabel(String(localized: "copy_condition"))
        SheetChipFlow {
            ForEach(Condition.allCases, id: \.self) { condition in
                ChoiceChip(CopyLabels.condition(condition), selected: model.draft.condition == condition) {
                    model.setCondition(condition)
                }
            }
        }
    }

    private var purchase: some View {
        let price = SheetTextField(
            String(localized: "copy_purchase_price"),
            text: Binding(get: { model.priceText }, set: { model.setPriceText($0) }),
            suffix: model.currency,
            error: !model.priceValid,
            keyboard: .decimalPad
        )
        let date = SecondaryButton(
            model.draft.purchaseDate.map { CopyLabels.formatDate($0) } ?? String(localized: "copy_bought_on"),
            fillWidth: true
        ) { pickingDate = true }
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.md) { price; date }
            } else {
                HStack(spacing: Spacing.md) {
                    price.frame(maxWidth: .infinity)
                    date.frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var shownCollections: [CollectionSummary] { liveCollections ?? collections }

    /// Follows the store's custom collections while the sheet is open (none in previews and tests).
    private func observeCollections() async {
        guard let store = container?.collections as? any CollectionStore else { return }
        for await list in store.observeCustomCollections() {
            let custom = list.filter { $0.kind == .custom }
            let known = Set(shownCollections.map(\.id))
            if let name = pendingNewName,
               let made = custom.first(where: { !known.contains($0.id) && binderNameKey($0.name) == binderNameKey(name) }) {
                pendingNewName = nil
                if !model.chosenCollections.contains(made.id) { model.toggleCollection(made.id) }
            }
            liveCollections = custom
        }
    }

    @ViewBuilder
    private var collectionChoices: some View {
        SheetFieldLabel(String(localized: "copy_collections"))
        SheetChipFlow {
            ChoiceChip(String(localized: "collections_only_all_cards"), selected: model.chosenCollections.isEmpty) {
                model.clearCollections()
            }
            ForEach(shownCollections, id: \.id) { collection in
                ChoiceChip(collection.name, selected: model.chosenCollections.contains(collection.id)) {
                    model.toggleCollection(collection.id)
                }
            }
            if onCreateCollection != nil {
                MenuChip(String(localized: "collections_new_description"), active: false, trailingIcon: .add) {
                    creatingCollection = true
                }
            }
        }
    }

    // MARK: Footer

    private var saveTitle: String { NSLocalizedString(model.isNew ? "copy_add" : "copy_save", comment: "") }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Pearl.outlineVariant).frame(height: 1).padding(.top, Spacing.sm)
            if writeFailed {
                Text("copy_save_failed")
                    .pearlText(.labelMedium)
                    .foregroundStyle(Pearl.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.top, Spacing.md)
            } else if model.changed {
                Text("copy_unsaved")
                    .pearlText(.labelMedium)
                    .foregroundStyle(Pearl.primary)
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.top, Spacing.md)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) {
                    SecondaryButton(String(localized: "cancel"), action: onDismiss)
                    PrimaryButton(saveTitle, enabled: model.canSave && !writing, fillWidth: true, action: save)
                }
                VStack(spacing: Spacing.sm) {
                    PrimaryButton(saveTitle, enabled: model.canSave && !writing, fillWidth: true, action: save)
                    SecondaryButton(String(localized: "cancel"), fillWidth: true, action: onDismiss)
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.md)
        }
    }

    private func save() {
        let copy = model.savedCopy()
        let collections = model.chosenCollections
        write { try await onSave(copy, collections) }
    }

    private func delete() {
        guard let onDelete else { return }
        write { try await onDelete() }
    }

    /// Runs a save or delete, closes the sheet once it is stored, and keeps it open with the error when it failed.
    private func write(_ work: @escaping @MainActor () async throws -> Void) {
        guard !writing else { return }
        writing = true
        writeFailed = false
        Task { @MainActor in
            defer { writing = false }
            do {
                try await work()
                onDismiss()
            } catch {
                writeFailed = true
                AccessibilityNotification.Announcement(String(localized: "copy_save_failed")).post()
            }
        }
    }
}

/// Room between the sheet's top edge and its title, where `.sheet` draws the drag handle.
let SheetTopInset: CGFloat = 24

// MARK: - Quantity buttons

/// A round 48 pt minus or plus for the quantity, on the quiet Pearl outline (`StepButton`).
private struct StepButton: View {
    let icon: PearlIcon
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        let content: Color = enabled ? Pearl.primary : Pearl.onSurface.opacity(0.38)
        Button(action: action) {
            PearlIconView(icon, size: 24)
                .foregroundStyle(content)
                .frame(width: Spacing.touchTarget, height: Spacing.touchTarget)
                .overlay(Circle().strokeBorder(enabled ? Pearl.outlineVariant : Pearl.onSurface.opacity(0.12), lineWidth: 1))
                .contentShape(Circle())
                .focusRing(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

// MARK: - Own photo

/// The own-photo row: label, thumbnail with pick/replace and remove next to it, and the hint under them.
private struct OwnPhotoField: View {
    let copyUuid: String
    let photo: CopyPhotoActions

    @State private var choosing = false
    @State private var item: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("copy_photo")
                .pearlText(.titleSmall)
                .foregroundStyle(Pearl.onSurface)
                .padding(.top, Spacing.sm)
            FlowLayout(spacing: Spacing.xs, lineSpacing: 0) {
                if photo.hasPhoto {
                    Button { photo.onView() } label: {
                        CardImage(source: .ownPhoto(copyUuid: copyUuid), localId: "", printedTotal: nil)
                            .frame(width: 56)
                            .contentShape(RoundedRectangle.pearl(PearlShapes.small))
                            .focusRing(RoundedRectangle.pearl(PearlShapes.small))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .accessibilityLabel(String(localized: "copy_photo"))
                    .accessibilityHint(String(localized: "viewer_open"))
                }
                TextAction(NSLocalizedString(photo.hasPhoto ? "copy_photo_replace" : "copy_photo_add", comment: "")) {
                    failed = false
                    choosing = true
                }
                if photo.hasPhoto {
                    TextAction(String(localized: "copy_photo_remove")) { photo.onRemove() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if failed {
                Text("copy_photo_failed")
                    .pearlText(.bodySmall)
                    .foregroundStyle(Pearl.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("copy_photo_hint")
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .photosPicker(isPresented: $choosing, selection: $item, matching: .images)
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task { await load(picked) }
        }
    }

    /// The picked image as JPEG bytes, which is what the card detail stores; a file that is no image says so (Android's
    /// `copy_photo_failed` toast).
    private func load(_ picked: PhotosPickerItem) async {
        defer { item = nil }
        guard let data = try? await picked.loadTransferable(type: Data.self),
              let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.9)
        else {
            failed = true
            return
        }
        failed = false
        photo.onPick(jpeg)
    }
}

// MARK: - Date

/// The purchase date picker (Android's `DatePickerDialog`): OK sets the day, Clear takes the date away.
struct CopyDateSheet: View {
    private let onSet: (LocalDate?) -> Void
    @State private var date: Date

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    /// `initial` nil starts on today. The picker works in UTC midnights, so a `LocalDate` stays the day it names
    /// whatever zone the phone is in.
    init(initial: LocalDate?, onSet: @escaping (LocalDate?) -> Void) {
        self.onSet = onSet
        let day = initial ?? Instant.now().localDate(in: .current)
        _date = State(initialValue: Date(timeIntervalSince1970: Double(day.epochDay) * 86_400))
    }

    static func localDate(of date: Date) -> LocalDate {
        LocalDate(epochDay: Int64((date.timeIntervalSince1970 / 86_400).rounded(.down)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SheetTitle(String(localized: "copy_pick_date"))
            DatePicker(String(localized: "copy_pick_date"), selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Pearl.primary)
                .environment(\.calendar, Self.utc)
                .environment(\.timeZone, Self.utc.timeZone)
            HStack(spacing: Spacing.sm) {
                Spacer(minLength: 0)
                TextAction(String(localized: "copy_clear_date")) { onSet(nil) }
                TextAction(String(localized: "ok")) { onSet(Self.localDate(of: date)) }
            }
        }
        .padding(.horizontal, Spacing.gutter)
        .padding(.top, SheetTopInset)
        .padding(.bottom, Spacing.sm)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(PearlShapes.extraLarge)
        .presentationBackground(Pearl.surfaceContainerLow)
    }
}
