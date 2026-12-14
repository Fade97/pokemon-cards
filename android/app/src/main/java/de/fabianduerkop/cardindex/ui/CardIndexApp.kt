// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui

import android.net.Uri
import de.fabianduerkop.cardindex.ui.collections.StatusBarIcons
import androidx.compose.runtime.LaunchedEffect
import de.fabianduerkop.cardindex.ui.collections.CardDetailScreen
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.isSystemInDarkTheme
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.search.SearchRoutes
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.navArgument
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.ui.collections.CollectionsRoutes
import de.fabianduerkop.cardindex.ui.review.ReviewViewModel
import de.fabianduerkop.cardindex.ui.search.SearchScreen
import kotlinx.coroutines.flow.filterNotNull
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import de.fabianduerkop.cardindex.data.appContainer
import de.fabianduerkop.cardindex.ui.packs.LanguagePickerScreen
import androidx.compose.ui.Modifier
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navigation
import de.fabianduerkop.cardindex.ui.collections.collectionsGraph
import de.fabianduerkop.cardindex.ui.contributions.ContributionConsentScreen
import de.fabianduerkop.cardindex.ui.contributions.ContributionsScreen
import de.fabianduerkop.cardindex.ui.lab.LabScreen
import de.fabianduerkop.cardindex.ui.components.DesignGalleryScreen
import de.fabianduerkop.cardindex.ui.navigation.AppNavigationBar
import de.fabianduerkop.cardindex.ui.navigation.TopLevelDestination
import de.fabianduerkop.cardindex.ui.review.ReviewScreen
import de.fabianduerkop.cardindex.ui.scan.ScanScreen
import de.fabianduerkop.cardindex.ui.search.searchGraph
import de.fabianduerkop.cardindex.ui.settings.LicensesScreen
import de.fabianduerkop.cardindex.ui.settings.SettingsScreen

internal data class LibraryTools(val dark: Boolean, val toggle: () -> Unit, val settings: () -> Unit)
internal val LocalLibraryTools = staticCompositionLocalOf { LibraryTools(false, {}, {}) }

/**
 * App shell: collection, scan and search in the bottom bar. Settings opens from the header. Edge-to-edge: the outer scaffold pads for the
 * navigation bar and consumes those insets, each screen's own top app bar handles the status bar.
 */
@Composable
fun CardIndexApp(navController: NavHostController = rememberNavController()) {
    val packs = LocalContext.current.appContainer.packs
    // First run (#39): pick the card languages before anything else. Answered once; Settings changes it later.
    var picking by rememberSaveable { mutableStateOf(!packs.pickerDone && packs.wanted.isEmpty() && packs.installed.value.isEmpty) }
    if (picking) {
        LanguagePickerScreen(onDone = { picking = false })
        return
    }
    val systemDark = isSystemInDarkTheme()
    var themeOverride by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val dark = themeOverride ?: systemDark
    StatusBarIcons(darkIcons = !dark)
    val tools = LibraryTools(
        dark,
        { themeOverride = (!dark).takeUnless { it == systemDark } },
        { navController.navigate(TopLevelDestination.SETTINGS.route) { launchSingleTop = true } },
    )
    CompositionLocalProvider(LocalLibraryTools provides tools) {
        LumifoilTheme(dark) { AppContent(navController) }
    }
}

@Composable
private fun AppContent(navController: NavHostController) {
    Scaffold(
        contentWindowInsets = WindowInsets(0),
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = { BottomBar(navController) },
    ) { padding ->
        NavHost(
            navController = navController,
            startDestination = TopLevelDestination.COLLECTIONS.route,
            modifier = Modifier.padding(padding).consumeWindowInsets(padding),
        ) {
            // Each tab is a nested graph named after its tab, so the bottom bar keeps the tab selected on the screens
            // opened from it (#101): Scan → review and lab, Settings → contribution consent, uploads and the gallery.
            navigation(startDestination = SCAN_HOME_ROUTE, route = TopLevelDestination.SCAN.route) {
                composable(SCAN_HOME_ROUTE) {
                    ScanScreen(
                        onOpenCard = { id, language ->
                            navController.navigate("scan/card/${Uri.encode(id)}/${Uri.encode(language)}")
                        },
                        onOpenReview = { navController.navigate(REVIEW_ROUTE) },
                        onOpenSearch = { navController.navigateTopLevel(TopLevelDestination.SEARCH, fresh = true) },
                        onOpenLab = { navController.navigate(LAB_ROUTE) },
                        onOpenLanguages = { navController.navigateTopLevel(TopLevelDestination.SETTINGS) },
                        onOpenCollections = { navController.navigateTopLevel(TopLevelDestination.COLLECTIONS) },
                        onOpenSet = { setId ->
                            navController.navigateTopLevel(TopLevelDestination.COLLECTIONS)
                            navController.navigate(CollectionsRoutes.set(setId))
                        },
                    )
                }
                composable(SCAN_CARD_ROUTE) {
                    CardDetailScreen(onBack = { navController.popBackStack() })
                }
                composable(LAB_ROUTE) { LabScreen() }
                composable(REVIEW_ROUTE) { entry ->
                    val review: ReviewViewModel = viewModel()
                    // The card picked in "Find the card" comes back through this entry's saved state (#129).
                    LaunchedEffect(entry) {
                        entry.savedStateHandle.getStateFlow<ArrayList<String>?>(PICKED_CARD, null).filterNotNull().collect { picked ->
                            val (itemId, cardId, language) = picked
                            review.useCard(itemId.toLong(), cardId, language)
                            entry.savedStateHandle[PICKED_CARD] = null
                        }
                    }
                    ReviewScreen(
                        onBack = { navController.popBackStack() },
                        onFindCard = { item -> navController.navigate(reviewPickRoute(item.entity.id, item.entity.numberRead)) },
                        viewModel = review,
                    )
                }
                composable(
                    REVIEW_PICK_ROUTE,
                    arguments = listOf(
                        navArgument(ARG_ITEM_ID) { type = NavType.LongType },
                        navArgument(ARG_QUERY) {
                            type = NavType.StringType
                            defaultValue = ""
                        },
                    ),
                ) { entry ->
                    val itemId = entry.arguments?.getLong(ARG_ITEM_ID) ?: return@composable
                    SearchScreen(
                        onOpenCard = { cardId, language ->
                            navController.previousBackStackEntry?.savedStateHandle?.set(
                                PICKED_CARD,
                                arrayListOf(itemId.toString(), cardId, language),
                            )
                            navController.popBackStack()
                        },
                        onOpenLanguages = { navController.navigateTopLevel(TopLevelDestination.SETTINGS) },
                        onBack = { navController.popBackStack() },
                        title = stringResource(R.string.review_find_title),
                    )
                }
            }
            collectionsGraph(
                navController,
                onOpenScan = { navController.navigateTopLevel(TopLevelDestination.SCAN) },
                // "Find a card" promises the search field: Search from its start, not a card opened there before (#249).
                onOpenSearch = { navController.navigateTopLevel(TopLevelDestination.SEARCH, fresh = true) },
            )
            searchGraph(
                navController,
                onOpenLanguages = { navController.navigateTopLevel(TopLevelDestination.SETTINGS) },
                onOpenScan = { navController.navigateTopLevel(TopLevelDestination.SCAN) },
            )
            navigation(startDestination = SETTINGS_HOME_ROUTE, route = TopLevelDestination.SETTINGS.route) {
                composable(SETTINGS_HOME_ROUTE) {
                    SettingsScreen(
                        onBack = { navController.popBackStack() },
                        onOpenConsent = { navController.navigate(CONSENT_ROUTE) },
                        onOpenContributions = { navController.navigate(CONTRIBUTIONS_ROUTE) },
                        onOpenDesignGallery = { navController.navigate(DESIGN_ROUTE) },
                        onOpenLicenses = { navController.navigate(LICENSES_ROUTE) },
                    )
                }
                composable(CONSENT_ROUTE) { ContributionConsentScreen(onBack = { navController.popBackStack() }) }
                composable(CONTRIBUTIONS_ROUTE) { ContributionsScreen(onBack = { navController.popBackStack() }) }
                composable(DESIGN_ROUTE) { DesignGalleryScreen(onBack = { navController.popBackStack() }) }
                composable(LICENSES_ROUTE) { LicensesScreen(onBack = { navController.popBackStack() }) }
            }
        }
    }
}

/** The start screens of the Scan and Settings tabs, inside the tab graphs. */
private const val SCAN_CARD_ROUTE = "scan/card/{${CollectionsRoutes.ARG_CARD_ID}}/{${CollectionsRoutes.ARG_LANGUAGE}}"
private const val SCAN_HOME_ROUTE = "scan/home"
private const val SETTINGS_HOME_ROUTE = "settings/home"

/** The recognition lab, a debug-only test bench reached from the Scan screen. */
private const val LAB_ROUTE = "lab"

/** The review queue of unsure scans, opened from the Scan screen's tray. */
private const val REVIEW_ROUTE = "review"

/**
 * Review's "Find the card" (#129): search as a picker for item [ARG_ITEM_ID], prefilled with the number read
 * ([ARG_QUERY] lands in the search's saved state under the same key). The pick goes back as [PICKED_CARD].
 */
private const val ARG_ITEM_ID = "itemId"
private const val ARG_QUERY = "query"
private const val REVIEW_PICK_ROUTE = "review/pick/{$ARG_ITEM_ID}?$ARG_QUERY={$ARG_QUERY}"
private const val PICKED_CARD = "review.pickedCard"

private fun reviewPickRoute(itemId: Long, query: String?) = "review/pick/$itemId?$ARG_QUERY=${Uri.encode(query.orEmpty())}"

/** Scan contributions (#14): the consent text, and the list of the user's uploads. */
private const val CONSENT_ROUTE = "contribute/consent"
private const val CONTRIBUTIONS_ROUTE = "contribute/mine"

/** The Pearl component gallery (#96), a debug-only page reached from Settings for checking the design system. */
private const val DESIGN_ROUTE = "design"

/** Open-source licenses (#136), from About in Settings. */
private const val LICENSES_ROUTE = "settings/licenses"

@Composable
private fun BottomBar(navController: NavHostController) {
    val backStackEntry by navController.currentBackStackEntryAsState()
    val current = backStackEntry?.destination
    when (current?.route) {
        null, CollectionsRoutes.CARD, SearchRoutes.CARD, SCAN_CARD_ROUTE, SCAN_HOME_ROUTE -> return
    }
    AppNavigationBar(
        isSelected = { destination -> current.hierarchy.any { it.route == destination.route } },
        onSelect = { destination ->
            val selected = current.hierarchy.any { it.route == destination.route }
            if (selected) {
                val home = when (destination) {
                    TopLevelDestination.COLLECTIONS -> CollectionsRoutes.HOME
                    TopLevelDestination.SCAN -> SCAN_HOME_ROUTE
                    TopLevelDestination.SEARCH -> SearchRoutes.HOME
                    TopLevelDestination.SETTINGS -> SETTINGS_HOME_ROUTE
                }
                if (current.route != home) navController.popBackStack(home, inclusive = false)
            } else {
                navController.navigateTopLevel(destination)
            }
        },
    )
}

/**
 * Switches to a tab as the bottom bar does: the tab left keeps its state, the tab opened gets its own back. With
 * [fresh] the opened tab starts at its first screen instead, for shortcuts that promise that screen (#249).
 */
private fun NavHostController.navigateTopLevel(destination: TopLevelDestination, fresh: Boolean = false) {
    if (fresh) clearBackStack(destination.route)
    navigate(destination.route) {
        popUpTo(graph.findStartDestination().id) { saveState = true }
        launchSingleTop = true
        restoreState = !fresh
    }
}
