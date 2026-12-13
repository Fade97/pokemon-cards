// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

extension CollectionsHome {
    /// The home's New sheet: `CollectionSheet` with `initial = null` (Pearl sheet, one solid button). Create stays
    /// disabled until there is a name that no other binder has (#221). Editing, the cover picker and Delete belong to
    /// the collection screen's sheet.
    struct NewCollectionSheet: View {
        /// `binderNameKey`s of the user's binders.
        let takenNames: Set<String>
        let onDismiss: () -> Void
        let onSave: (_ name: String, _ description: String?) -> Void

        @State private var name = ""
        @State private var description = ""
        @FocusState private var nameFocused: Bool

        var body: some View {
            let taken = takenNames.contains(CollectionsHome.binderNameKey(name))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(CollectionsHome.text("collection_new_title"))
                        .pearlText(.headlineSmall)
                        .foregroundStyle(Pearl.onSurface)
                        .accessibilityAddTraits(.isHeader)
                    Text(CollectionsHome.text("collection_new_hint"))
                        .pearlText(.bodyMedium)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.xs)
                        .padding(.bottom, Spacing.lg)
                    field(
                        label: CollectionsHome.text("collection_name"),
                        placeholder: CollectionsHome.text("collection_name_placeholder"),
                        text: $name,
                        error: taken
                    )
                    .focused($nameFocused)
                    if taken {
                        Text(CollectionsHome.text("collection_name_taken"))
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.error)
                            .padding(.top, Spacing.xs)
                            .padding(.horizontal, Spacing.lg)
                    }
                    field(
                        label: CollectionsHome.text("collection_description"),
                        placeholder: "",
                        text: $description,
                        error: false,
                        lines: 2
                    )
                    .padding(.top, Spacing.md)
                    HStack(spacing: Spacing.sm) {
                        SecondaryButton(CollectionsHome.text("cancel"), action: onDismiss)
                        PrimaryButton(
                            CollectionsHome.text("collection_create"),
                            enabled: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !taken,
                            fillWidth: true
                        ) {
                            let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
                            onSave(name, trimmed.isEmpty ? nil : description)
                        }
                    }
                    .padding(.vertical, Spacing.lg)
                }
                .padding(.horizontal, CollectionsHome.screenPadding)
                .padding(.top, Spacing.xl)
            }
            .background(Pearl.surfaceContainerLow.ignoresSafeArea())
            .presentationDetents([.large])
            .presentationCornerRadius(PearlShapes.extraLarge)
            .onAppear { nameFocused = true }
        }

        /// An outlined field with its label above, Pearl's medium corner.
        private func field(label: String, placeholder: String, text: Binding<String>, error: Bool, lines: Int = 1) -> some View {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(label)
                    .pearlText(.labelMedium)
                    .foregroundStyle(error ? Pearl.error : Pearl.onSurfaceVariant)
                TextField(placeholder, text: text, axis: lines > 1 ? .vertical : .horizontal)
                    .lineLimit(lines...max(lines, 4))
                    .textInputAutocapitalization(.sentences)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.md)
                    .frame(minHeight: 56)
                    .overlay(
                        RoundedRectangle.pearl(PearlShapes.medium)
                            .strokeBorder(error ? Pearl.error : Pearl.outline, lineWidth: error ? 2 : 1)
                    )
                    .accessibilityLabel(label)
            }
        }
    }
}
