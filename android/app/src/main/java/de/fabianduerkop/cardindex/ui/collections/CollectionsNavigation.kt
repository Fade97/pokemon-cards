// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import android.net.Uri
import androidx.navigation.NavController
import androidx.navigation.NavGraphBuilder
import androidx.navigation.NavType
import androidx.navigation.compose.composable
import androidx.navigation.navArgument
import androidx.navigation.navDeepLink
import androidx.navigation.navigation
import de.fabianduerkop.cardindex.data.alerts.PriceAlertNotifications
import de.fabianduerkop.cardindex.ui.navigation.TopLevelDestination

/** Routes inside the Collections tab. The tab's own route is the nested graph, so the bottom bar stays selected. */
object CollectionsRoutes {
    const val ARG_SET_ID = "setId"
    const val ARG_CARD_ID = "cardId"
    const val ARG_LANGUAGE = "language"
    const val ARG_COLLECTION_ID = "collectionId"

    /** Languages chosen on Collections ("de,en"), so the set opens filtered the same way (#218); absent for all. */
    const val ARG_LANGUAGES = "languages"

    /** Collection id of the All cards list, which has no row of its own. */
    const val ALL_CARDS = -1L

    const val HOME = "collections/home"
    const val ORGANIZE = "collections/organize"
    const val SET = "collections/set/{$ARG_SET_ID}?$ARG_LANGUAGES={$ARG_LANGUAGES}"
    const val CARD = "collections/card/{$ARG_CARD_ID}/{$ARG_LANGUAGE}"
    const val COLLECTION = "collections/collection/{$ARG_COLLECTION_ID}"
    const val WISHLIST = "collections/wishlist"

    fun set(setId: String, languages: Collection<String> = emptyList()): String {
        val base = "collections/set/${Uri.encode(setId)}"
        return if (languages.isEmpty()) base else "$base?$ARG_LANGUAGES=${Uri.encode(languages.sorted().joinToString(","))}"
    }
    fun card(cardId: String, language: String) = "collections/card/${Uri.encode(cardId)}/${Uri.encode(language)}"
    fun collection(id: Long) = "collections/collection/$id"
}

/**
 * [onOpenScan] is the header shortcut on the Collections home (ADR 0014): it switches to the Scan tab; empty
 * collections use it too (#174). [onOpenSearch] switches to Search, from an empty wishlist.
 */
fun NavGraphBuilder.collectionsGraph(navController: NavController, onOpenScan: () -> Unit, onOpenSearch: () -> Unit) {
    navigation(startDestination = CollectionsRoutes.HOME, route = TopLevelDestination.COLLECTIONS.route) {
        composable(CollectionsRoutes.HOME) {
            BrowseSource {
                LibraryScreen(
                    onOpenSet = { navController.navigate(CollectionsRoutes.set(it)) },
                    onOpenCollection = { navController.navigate(CollectionsRoutes.collection(it)) },
                    onOrganize = { navController.navigate(CollectionsRoutes.ORGANIZE) },
                    onSearch = onOpenSearch,
                    onScan = onOpenScan,
                    onOpenCard = { id, language -> navController.navigate(CollectionsRoutes.card(id, language)) },
                )
            }
        }
        composable(CollectionsRoutes.ORGANIZE) {
            CollectionsScreen(
                onBack = { navController.popBackStack() },
                onOpenSet = { id, languages -> navController.navigate(CollectionsRoutes.set(id, languages)) },
                onOpenCollection = { navController.navigate(CollectionsRoutes.collection(it)) },
                onOpenScan = onOpenScan,
                onOpenWishlist = { navController.navigate(CollectionsRoutes.WISHLIST) },
                onOpenCard = { id, language -> navController.navigate(CollectionsRoutes.card(id, language)) },
                onOpenSearch = onOpenSearch,
            )
        }
        composable(CollectionsRoutes.WISHLIST) {
            WishlistScreen(
                onBack = { navController.popBackStack() },
                onOpenCard = { id, language -> navController.navigate(CollectionsRoutes.card(id, language)) },
                onOpenSearch = onOpenSearch,
            )
        }
        composable(
            CollectionsRoutes.SET,
            arguments = listOf(
                navArgument(CollectionsRoutes.ARG_LANGUAGES) {
                    type = NavType.StringType
                    nullable = true
                    defaultValue = null
                },
            ),
        ) {
            SetDetailScreen(
                onBack = { navController.popBackStack() },
                onOpenCard = { id, language -> navController.navigate(CollectionsRoutes.card(id, language)) },
            )
        }
        // A price-alert notification opens the card it is about (#76).
        composable(
            CollectionsRoutes.CARD,
            deepLinks = listOf(navDeepLink { uriPattern = PriceAlertNotifications.CARD_URI_PATTERN }),
        ) { entry ->
            BrowseDetail(navController, entry, CollectionsRoutes::card)
        }
        composable(CollectionsRoutes.COLLECTION) {
            CollectionDetailScreen(
                onBack = { navController.popBackStack() },
                onOpenCard = { id, language -> navController.navigate(CollectionsRoutes.card(id, language)) },
                onOpenScan = onOpenScan,
            )
        }
    }
}
