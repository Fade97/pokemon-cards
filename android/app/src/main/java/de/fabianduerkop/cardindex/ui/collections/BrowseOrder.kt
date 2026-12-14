// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavController

/** Keep the exact sort/filter order at the moment a row was opened. Never parcel a whole collection. */
internal class BrowseOrder : ViewModel() {
    var cards: List<PrintKey> = emptyList()
}

internal val LocalBrowseOrder = staticCompositionLocalOf { BrowseOrder() }

@Composable
internal fun BrowseSource(content: @Composable () -> Unit) {
    val order = viewModel<BrowseOrder>()
    CompositionLocalProvider(LocalBrowseOrder provides order, content = content)
}

/**
 * The list entry owns the snapshot. Swiping replaces only the detail entry, so Back always returns
 * to the same scroll position. Notifications and restored processes can still open a single card.
 */
@Composable
internal fun BrowseDetail(
    controller: NavController,
    entry: NavBackStackEntry,
    route: (String, String) -> String,
) {
    val source = remember(entry) { controller.previousBackStackEntry }
    val order = if (source != null) viewModel<BrowseOrder>(source) else remember { BrowseOrder() }
    CompositionLocalProvider(LocalBrowseOrder provides order) {
        CardDetailScreen(
            onBack = { controller.popBackStack() },
            onBrowse = { id, language ->
                if (controller.currentBackStackEntry == entry) {
                    controller.navigate(route(id, language)) {
                        popUpTo(entry.destination.id) { inclusive = true }
                    }
                }
            },
        )
    }
}

/** The previous and next print around [key] in [order], wrapping; null when [key] is not in it or it has only one. */
internal fun browseNeighbours(order: List<PrintKey>, key: PrintKey): Pair<PrintKey, PrintKey>? {
    if (order.size < 2) return null
    val index = order.indexOf(key)
    if (index < 0) return null
    return order[(index - 1 + order.size) % order.size] to order[(index + 1) % order.size]
}
