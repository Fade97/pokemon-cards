// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.components.ChoiceChip
import de.fabianduerkop.cardindex.ui.components.DetailScaffold
import de.fabianduerkop.cardindex.ui.components.PlaceholderText
import de.fabianduerkop.cardindex.ui.components.SecondaryButton
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import de.fabianduerkop.cardindex.ui.theme.Spacing

/**
 * A custom collection or All cards: the copies in it, sortable, each with its price and that price's
 * weekly change (#173; direction only without Pro, #186). Tapping a copy opens its card. Scanning into the binder and
 * adding copies already owned stay available at any size (screen audit); deleting the binder asks first.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CollectionDetailScreen(
    onBack: () -> Unit,
    onOpenCard: (cardId: String, language: String) -> Unit,
    onOpenScan: () -> Unit = {},
    viewModel: CollectionDetailViewModel = viewModel(
        factory = containerViewModelFactory { container, saved ->
            CollectionDetailViewModel(
                container.collections,
                container.prices,
                container.primaryPriceSource,
                saved,
                container.priceHistory,
                container.entitlements.isPro,
                chooseScanTarget = container.scanTarget::choose,
                photos = container.ownPhotos,
            )
        },
    ),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val weekly by viewModel.weeklyChanges.collectAsStateWithLifecycle()
    var editing by rememberSaveable { mutableStateOf(false) }
    var adding by rememberSaveable { mutableStateOf(false) }
    val collection = state.collection

    DetailScaffold(
        title = collection?.name ?: stringResource(R.string.collections_all_cards),
        onBack = onBack,
        actions = {
            if (collection != null) {
                TextAction(
                    stringResource(R.string.collections_edit),
                    onClick = { editing = true },
                    contentDescription = stringResource(R.string.collection_edit_title),
                )
            }
        },
    ) { padding ->
        when {
            state.loading -> Unit
            state.missing -> PlaceholderText(
                stringResource(R.string.collections_set_unknown),
                Modifier.padding(padding).padding(ScreenPadding),
            )
            else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = padding) {
                val empty = state.copies.isEmpty()
                item {
                    Column(Modifier.padding(horizontal = ScreenPadding)) {
                        collection?.description?.takeIf { it.isNotBlank() }?.let {
                            Text(
                                it,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(bottom = Spacing.sm),
                            )
                        }
                        if (empty) {
                            // An empty binder is worth €0.00; "No price" stays for cards without one (screen audit).
                            Text(
                                Money.format(0L, state.value?.currency ?: Money.localCurrency()),
                                style = MaterialTheme.typography.displayMedium,
                                modifier = Modifier.padding(top = Spacing.xs),
                            )
                            Text(
                                pluralStringResource(R.plurals.collections_cards_count, 0, 0),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        } else {
                            ValueSummary(
                                value = state.value,
                                caption = pluralStringResource(R.plurals.collections_cards_count, state.cardCount, state.cardCount),
                                label = state.value?.let { stringResource(it.source.label()) },
                            )
                        }
                        // Targeted scan stays available however full the binder is; adding owned copies sits beside it.
                        FlowRow(
                            Modifier.fillMaxWidth().padding(top = Spacing.md),
                            horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
                            verticalArrangement = Arrangement.spacedBy(Spacing.sm),
                        ) {
                            SecondaryButton(
                                stringResource(
                                    if (collection != null) R.string.collections_collection_scan else R.string.collections_all_empty_scan,
                                ),
                                onClick = { viewModel.scanHere(onOpenScan) },
                            )
                            if (collection != null) {
                                SecondaryButton(stringResource(R.string.binder_add_owned), onClick = { adding = true })
                            }
                        }
                        HorizontalDivider(Modifier.padding(top = Spacing.md), color = MaterialTheme.colorScheme.outlineVariant)
                    }
                }
                if (empty) {
                    item {
                        PlaceholderText(
                            stringResource(if (collection != null) R.string.binder_empty else R.string.binder_all_empty),
                            Modifier.padding(horizontal = ScreenPadding, vertical = Spacing.lg),
                        )
                    }
                } else {
                    // Sorting only once there is something to sort.
                    item {
                        FlowRow(
                            Modifier.fillMaxWidth().padding(horizontal = ScreenPadding, vertical = Spacing.sm),
                            horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
                            verticalArrangement = Arrangement.Center,
                        ) {
                            Text(
                                stringResource(R.string.collections_sort_by),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.align(Alignment.CenterVertically),
                            )
                            CopySort.entries.forEach { sort ->
                                ChoiceChip(state.sort == sort, { viewModel.setSort(sort) }, stringResource(sort.label()))
                            }
                        }
                    }
                }
                items(state.copies, key = { it.copy.id }) { item ->
                    BinderCopyRow(
                        item = item,
                        onClick = { onOpenCard(item.card.id, item.card.language) },
                        trailing = { stacked ->
                            QuoteColumn(
                                state.quotes[item.copy.id],
                                languageName(item.card.language),
                                state.value?.currency,
                                stacked,
                                change = weekly[item.copy.id],
                            )
                        },
                    )
                }
            }
        }
    }

    if (adding && collection != null) {
        AddCopiesSheet(collectionId = collection.id, binderName = collection.name, onDismiss = { adding = false })
    }

    if (editing && collection != null) {
        val takenNames by viewModel.otherBinderNames.collectAsStateWithLifecycle()
        CollectionSheet(
            initial = collection,
            takenNames = takenNames,
            onDismiss = { editing = false },
            onSave = { name, description, cover ->
                viewModel.update(name, description, cover)
                editing = false
            },
            onDelete = {
                editing = false
                viewModel.delete()
                onBack()
            },
            cover = state.cover,
            automaticCover = state.automaticCover,
            coverChoices = state.coverChoices,
            photos = state.photos,
        )
    }
}

private fun CopySort.label(): Int = when (this) {
    CopySort.VALUE -> R.string.collections_sort_value
    CopySort.NUMBER -> R.string.collections_sort_number
    CopySort.NEWEST -> R.string.collections_sort_newest
}
