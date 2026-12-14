// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.prices.HistoryRange
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import de.fabianduerkop.cardindex.ui.theme.Spacing

/*
 * Pieces of the former Sets and binders manager that the single Collection home ([LibraryScreen]) keeps: the
 * language-filtered sets with their weekly changes, pinned set and recaps come from [CollectionsViewModel]; the value
 * breakdown is what tapping the home's value opens.
 */

/** The manager's view model, now owned by the Collection home. It remembers the last section for the next start. */
@Composable
internal fun collectionsViewModel(): CollectionsViewModel = viewModel(
    factory = containerViewModelFactory { container, _ ->
        val settings = container.settings
        CollectionsViewModel(
            container.collections,
            container.prices,
            container.primaryPriceSource,
            container.priceHistory,
            container.entitlements.isPro,
            settings.featuredSetFlow,
            storedView = settings.collectionsView,
            saveView = { settings.collectionsView = it },
            openedRecaps = settings.openedRecaps,
            markRecapOpened = { settings.openedRecaps = settings.openedRecaps + it },
            photos = container.ownPhotos,
        )
    },
)

/** The home and its value breakdown show the same binder total, cover and price coverage. */
internal fun LazyListScope.customBinderItems(state: CollectionsUiState, onOpenCollection: (Long) -> Unit) {
    items(state.collections, key = { "binder/${it.id}" }, contentType = { "binder" }) { binder ->
        LibraryBinderEntry(binder, state.covers[binder.id], state.photos, state.binderValues.getValue(binder.id)) {
            onOpenCollection(binder.id)
        }
    }
}

/**
 * What tapping the home's value opens (ADR 0010, Sunprint): the market and its basis, coverage and price date, Pro's
 * portfolio chart with its ranges, why binder values may add up to more than the total, and ready recaps.
 * [onOpenCopies] shows every copy record (the former All cards list).
 */
@Composable
internal fun ValueBreakdown(
    state: CollectionsUiState,
    portfolio: HistoryUiState?,
    sharedCopies: Int,
    recaps: List<RecapEntry>,
    onPortfolioRange: (HistoryRange) -> Unit,
    onOpenCopies: () -> Unit,
    onOpenRecap: (RecapEntry) -> Unit,
) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(bottom = Spacing.lg)) {
        Text(
            stringResource(R.string.library_value_breakdown),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.padding(horizontal = ScreenPadding).padding(bottom = Spacing.sm).semantics { heading() },
        )
        ValueHeader(state, portfolio, onPortfolioRange, onOpenAll = onOpenCopies)
        val value = state.value
        if (value != null && sharedCopies > 0) {
            val sum = binderSumMinor(state.binderValues.values, value.currency)
            Text(
                pluralStringResource(
                    R.plurals.library_value_overlap,
                    sharedCopies,
                    Money.format(sum, value.currency),
                    sharedCopies,
                ),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = ScreenPadding).padding(top = Spacing.md),
            )
        }
        recaps.forEach { entry -> RecapRow(entry, onClick = { onOpenRecap(entry) }) }
    }
}

/**
 * The value summary: every copy once in the main market, labelled with its source, the newest market date, and a
 * link to every copy. With Pro the portfolio chart follows (#17) with its ranges.
 */
@Composable
private fun ValueHeader(
    state: CollectionsUiState,
    portfolio: HistoryUiState?,
    onPortfolioRange: (HistoryRange) -> Unit,
    onOpenAll: () -> Unit,
) {
    Column(Modifier.padding(horizontal = ScreenPadding)) {
        // "Value of priced copies" while some copies have no price, so the big number never reads as the whole
        // collection's worth before the coverage line under it is read (#221).
        val partial = (state.value?.unpricedCopies ?: 0) > 0
        ValueSummary(
            value = state.value,
            caption = pluralStringResource(R.plurals.collections_summary, state.totalCopies, state.totalCopies),
            label = stringResource(
                when {
                    state.source == PriceSource.CARDMARKET && partial -> R.string.collections_value_label_cardmarket_partial
                    state.source == PriceSource.CARDMARKET -> R.string.collections_value_label_cardmarket
                    partial -> R.string.collections_value_label_tcgplayer_partial
                    else -> R.string.collections_value_label_tcgplayer
                },
            ),
            priceDate = state.priceDate,
            onCaptionClick = onOpenAll,
        )
        if (portfolio != null) {
            PriceHistoryBlock(portfolio, onRange = onPortfolioRange, modifier = Modifier.padding(top = Spacing.md))
            Text(
                stringResource(R.string.history_portfolio_hint),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = Spacing.xs),
            )
        }
    }
}
