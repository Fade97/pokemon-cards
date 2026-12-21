// SPDX-License-Identifier: GPL-3.0-or-later
import FoilarkCore
import SwiftUI

/// The widest the content gets on an iPad, so rows do not stretch across the whole detail pane.
private let detailColumnWidth: CGFloat = 720

extension View {
    /// Centres the content in a column of at most `detailColumnWidth`: one column on iPad, as Search and the card
    /// detail keep theirs.
    func collectionColumn() -> some View {
        frame(maxWidth: detailColumnWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// A custom collection or All cards: the copies in it, sortable, each with its price and that price's weekly change
/// (#173; direction only without Pro, #186). Tapping a copy opens its card. The bar's Edit opens the collection sheet
/// (rename, description, cover, delete) for a custom collection. Port of `CollectionDetailScreen` in
/// `ui/collections/CollectionDetailScreen.kt`.
struct CollectionDetailScreen: View {
    let model: CollectionDetailViewModel
    var onBack: () -> Void = {}
    var onOpenCard: (_ cardId: String, _ language: String) -> Void = { _, _ in }
    /// Opens the Scan tab, the one way to fill an empty collection (#174).
    var onOpenScan: () -> Void = {}
    /// Lays the list out at full height without a scroll view, for `ImageRenderer` (it cannot draw lazy stacks).
    var scrollable = true

    @State private var editing = false
    @Environment(\.collectionEditSheet) private var editSheet

    var body: some View {
        let state = model.state
        DetailScaffold(
            title: state.collection?.name ?? String(localized: "collections_all_cards"),
            onBack: onBack,
            actions: {
                if state.collection != nil {
                    TextAction(
                        PriceLabels.string("collections_edit"),
                        accessibilityLabel: PriceLabels.string("collection_edit_title")
                    ) { editing = true }
                }
            },
            bottomBar: { EmptyView() },
            content: { content(state) }
        )
        .sheet(isPresented: $editing) {
            if let collection = model.state.collection { editContent(collection).escapeDismisses() }
        }
    }

    @ViewBuilder
    private func content(_ state: CollectionDetailUiState) -> some View {
        if state.loading {
            Color.clear
        } else if state.missing {
            PlaceholderText(PriceLabels.string("collections_set_unknown"))
                .padding(Spacing.gutter)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if scrollable {
            PearlScrollView {
                LazyVStack(alignment: .leading, spacing: 0) { items(state) }
                    .collectionColumn()
            }
        } else {
            VStack(alignment: .leading, spacing: 0) { items(state) }
                .collectionColumn()
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func items(_ state: CollectionDetailUiState) -> some View {
        header(state)
        sortRow(state)
        if state.copies.isEmpty { empty(state) }
        ForEach(state.copies, id: \.copy.id) { item in
            CopyRow(
                item: item,
                memberships: [],
                showCard: true,
                trailing: { stacked in
                    AnyView(
                        QuoteColumn(
                            quote: state.quotes[item.copy.id],
                            secondLine: CollectionDetail.Labels.languageName(item.card.language),
                            totalCurrency: state.value?.currency,
                            stacked: stacked,
                            change: model.weeklyChanges[item.copy.id]
                        )
                    )
                },
                onClick: { onOpenCard(item.card.id, item.card.language) }
            )
        }
    }

    /// The description, the value in the main market and how many copies it covers.
    private func header(_ state: CollectionDetailUiState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let description = state.collection?.description, !description.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(description)
                    .pearlText(.bodyMedium)
                    .foregroundStyle(Pearl.onSurfaceVariant)
                    .padding(.bottom, Spacing.sm)
            }
            CollectionDetail.ValueSummary(
                value: state.value,
                caption: CollectionDetail.Labels.cardsCount(state.cardCount),
                label: CollectionDetail.Labels.valueLabel(state.value)
            )
            Rectangle()
                .fill(Pearl.outlineVariant)
                .frame(height: 1)
                .padding(.top, Spacing.md)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.gutter)
    }

    /// "Sort by" and one chip per order; wraps at large text sizes.
    private func sortRow(_ state: CollectionDetailUiState) -> some View {
        FlowLayout(spacing: Spacing.sm, lineSpacing: 0) {
            Text(PriceLabels.string("collections_sort_by"))
                .pearlText(.bodySmall)
                .foregroundStyle(Pearl.onSurfaceVariant)
            ForEach(CollectionDetail.CopySort.allCases, id: \.self) { sort in
                ChoiceChip(PriceLabels.string(sort.labelKey), selected: state.sort == sort) { model.setSort(sort) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.sm)
    }

    /// Nothing in here yet, and the one way to fill it (#174): scanning straight into this collection.
    private func empty(_ state: CollectionDetailUiState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PlaceholderText(PriceLabels.string("collections_collection_empty"))
            SecondaryButton(
                PriceLabels.string(state.collection != nil ? "collections_collection_scan" : "collections_all_empty_scan")
            ) { model.scanHere(openScan: onOpenScan) }
                .padding(.top, Spacing.md)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.gutter)
        .padding(.vertical, Spacing.md)
    }

    // MARK: Edit sheet

    @ViewBuilder
    private func editContent(_ collection: CollectionEntity) -> some View {
        let state = model.state
        let request = CollectionEditRequest(
            collection: collection,
            takenNames: model.otherBinderNames,
            cover: state.cover,
            automaticCover: state.automaticCover,
            coverChoices: state.coverChoices,
            photos: state.photos,
            onSave: { name, description, cover in
                model.update(name: name, description: description, coverCopyUuid: cover)
                editing = false
            },
            onDelete: {
                editing = false
                model.delete()
                onBack()
            },
            onDismiss: { editing = false }
        )
        if let editSheet {
            editSheet.make(request)
        } else {
            CollectionSheet(request: request)
        }
    }
}

// MARK: - Value summary

extension CollectionDetail {
    /// The value summary of the Pearl collection screens: what the cards are worth in the main market, with its source
    /// (`label`) above and, when some copies have no price, how many it covers below (#161). Only real values: without
    /// any price it says "No prices yet". Port of `ValueSummary` in `CollectionComponents.kt`, without the price date
    /// and the caption link, which the detail screens don't use.
    struct ValueSummary: View {
        let value: CollectionValue?
        let caption: String
        var label: String? = nil

        var body: some View {
            let amount = Labels.valueAmount(value)
            VStack(alignment: .leading, spacing: 0) {
                if let label {
                    Text(label).pearlText(.bodySmall).foregroundStyle(Pearl.onSurfaceVariant)
                }
                Text(amount ?? PriceLabels.string("collections_no_prices"))
                    .pearlText(amount != nil ? .displayMedium : .headlineSmall)
                    .foregroundStyle(amount != nil ? Pearl.onSurface : Pearl.onSurfaceVariant)
                    .padding(.top, Spacing.xs)
                if let coverage = Labels.valueCoverage(value) {
                    // One line while it fits, else each part on its own line (#218, #250).
                    JoinedText(parts: [coverage], style: .bodySmall, color: Pearl.onSurfaceVariant)
                        .padding(.top, Spacing.xs)
                }
                Text(caption)
                    .pearlText(PearlTextStyle.bodySmall.withWeight(600))
                    .foregroundStyle(Pearl.onSurface)
                    .padding(.top, Spacing.xs)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
