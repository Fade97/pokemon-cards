// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

extension CollectionDetail {
    /// The sheet that edits a binder when no collection sheet is in the environment (`collectionEditSheet`): name,
    /// description, Delete and one solid Save, as Android's `CollectionSheet` without the cover picker. A name another
    /// binder has can't be saved (#221). The collection sheet feature replaces it with the full sheet.
    struct BasicEditSheet: View {
        let request: CollectionEditRequest
        @State private var name: String
        @State private var description: String

        init(request: CollectionEditRequest) {
            self.request = request
            _name = State(initialValue: request.collection.name)
            _description = State(initialValue: request.collection.description ?? "")
        }

        private var taken: Bool { request.takenNames.contains(CollectionDetail.binderNameKey(name)) }
        private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !taken }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PriceLabels.string("collection_edit_title"))
                        .pearlText(.headlineSmall)
                        .foregroundStyle(Pearl.onSurface)
                        .accessibilityAddTraits(.isHeader)
                    Text(PriceLabels.string("collection_new_hint"))
                        .pearlText(.bodyMedium)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.xs)
                        .padding(.bottom, Spacing.lg)
                    field(PriceLabels.string("collection_name"), text: $name, invalid: taken)
                    if taken {
                        Text(PriceLabels.string("collection_name_taken"))
                            .pearlText(.bodySmall)
                            .foregroundStyle(Pearl.error)
                            .padding(.top, Spacing.xs)
                    }
                    field(PriceLabels.string("collection_description"), text: $description, multiline: true)
                        .padding(.top, Spacing.md)
                    TextAction(PriceLabels.string("collection_delete"), destructive: true) { request.onDelete() }
                        .padding(.top, Spacing.sm)
                    Text(PriceLabels.string("collection_delete_hint"))
                        .pearlText(.bodySmall)
                        .foregroundStyle(Pearl.onSurfaceVariant)
                        .padding(.horizontal, Spacing.md)
                    HStack(spacing: Spacing.sm) {
                        SecondaryButton(PriceLabels.string("cancel")) { request.onDismiss() }
                        PrimaryButton(PriceLabels.string("collection_save"), enabled: canSave, fillWidth: true) { save() }
                    }
                    .padding(.vertical, Spacing.lg)
                }
                .padding(.horizontal, Spacing.gutter)
                .padding(.top, Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Pearl.surfaceContainerLow.ignoresSafeArea())
            .presentationDetents([.large])
        }

        private func save() {
            let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
            // The picked cover stays; Automatic stays Automatic.
            let cover = request.cover.flatMap { $0.picked ? $0.copy.copy.uuid : nil }
            request.onSave(name.trimmingCharacters(in: .whitespacesAndNewlines), trimmed.isEmpty ? nil : trimmed, cover)
        }

        private func field(_ label: String, text: Binding<String>, multiline: Bool = false, invalid: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(label).pearlText(.labelMedium).foregroundStyle(invalid ? Pearl.error : Pearl.onSurfaceVariant)
                TextField("", text: text, axis: multiline ? .vertical : .horizontal)
                    .lineLimit(multiline ? 2...6 : 1...1)
                    .pearlText(.bodyLarge)
                    .foregroundStyle(Pearl.onSurface)
                    .tint(Pearl.primary)
                    .textInputAutocapitalization(.sentences)
                    .padding(Spacing.md)
                    .frame(minHeight: 56, alignment: .topLeading)
                    .overlay(
                        RoundedRectangle.pearl(PearlShapes.medium)
                            .stroke(invalid ? Pearl.error : Pearl.outline, lineWidth: invalid ? 2 : 1)
                    )
            }
        }
    }
}
