// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui

import android.net.Uri
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import de.fabianduerkop.cardindex.data.settings.Appearance
import de.fabianduerkop.cardindex.debug.DebugTools
import de.fabianduerkop.cardindex.ui.components.DemoBrand
import de.fabianduerkop.cardindex.ui.components.DemoHeaderHeight
import de.fabianduerkop.cardindex.ui.components.DemoSystemBars
import de.fabianduerkop.cardindex.ui.components.DetailScaffold
import de.fabianduerkop.cardindex.ui.collections.StatusBarIcons
import androidx.compose.runtime.LaunchedEffect
import de.fabianduerkop.cardindex.ui.collections.CardDetailScreen
import de.fabianduerkop.cardindex.ui.collections.SetDetailScreen
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.isSystemInDarkTheme
import de.fabianduerkop.cardindex.ui.components.LocalVideoDemo
import de.fabianduerkop.cardindex.ui.components.demoBrandTop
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
import de.fabianduerkop.cardindex.BuildConfig
import de.fabianduerkop.cardindex.ui.grading.GradingScreen
import de.fabianduerkop.cardindex.ui.lab.CaptureLabScreen
import de.fabianduerkop.cardindex.ui.lab.LabScreen
import de.fabianduerkop.cardindex.ui.components.DesignGalleryScreen
import de.fabianduerkop.cardindex.ui.navigation.AppNavigationBar
import de.fabianduerkop.cardindex.ui.navigation.TopLevelDestination
import de.fabianduerkop.cardindex.ui.review.ReviewScreen
import de.fabianduerkop.cardindex.ui.scan.ScanScreen
import de.fabianduerkop.cardindex.ui.search.searchGraph
import de.fabianduerkop.cardindex.ui.settings.LicensesScreen
import de.fabianduerkop.cardindex.ui.settings.SettingsScreen
import de.fabianduerkop.cardindex.ui.settings.UsageStatsConsentScreen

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
    val settings = LocalContext.current.appContainer.settings
    val appearance by settings.appearanceFlow.collectAsStateWithLifecycle(settings.appearance)
    val dark = when (appearance) {
        Appearance.SYSTEM -> systemDark
        Appearance.DARK -> true
        Appearance.LIGHT -> false
    }
    StatusBarIcons(darkIcons = !dark)
    val tools = LibraryTools(
        dark,
        { settings.appearance = if (dark) Appearance.LIGHT else Appearance.DARK },
        { navController.navigate(SETTINGS_ROUTE) { launchSingleTop = true } },
    )
    val demo by settings.videoDemoFlow.collectAsStateWithLifecycle(settings.videoDemo)
    CompositionLocalProvider(LocalLibraryTools provides tools, LocalVideoDemo provides demo) {
        LumifoilTheme(dark) {
            if (demo) DemoSystemBars()
            AppContent(navController)
        }
    }
}

@Composable
private fun AppContent(navController: NavHostController) {
    val demo = LocalVideoDemo.current
    val current by navController.currentBackStackEntryAsState()
    val route = current?.destination?.route
    val scanner = route == SCAN_HOME_ROUTE
    val card = route == CollectionsRoutes.CARD || route == SearchRoutes.CARD || route == SCAN_CARD_ROUTE
    // These screens reserve the corner in their own toolbar or artwork. Other routes, including future
    // ones, start below the brand. Keep the brand outside NavHost so transitions never fade or move it.
    val inset = if (demo && !scanner && !card && route != CollectionsRoutes.HOME) DemoHeaderHeight + demoBrandTop() else 0.dp
    Scaffold(
        contentWindowInsets = WindowInsets(0),
        containerColor = if (demo && scanner) LumifoilTheme.colors.camera.background else MaterialTheme.colorScheme.background,
        bottomBar = { BottomBar(navController) },
    ) { padding ->
        val frame = if (demo) Modifier.windowInsetsPadding(
            WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom),
        ) else Modifier
        NavHost(
            navController = navController,
            startDestination = TopLevelDestination.COLLECTIONS.route,
            modifier = frame.padding(padding).consumeWindowInsets(padding)
                .padding(top = inset).consumeWindowInsets(PaddingValues(top = inset)),
        ) {
            // Scan opens above its caller. Saving just this graph keeps the batch when the camera is reopened.
            navigation(startDestination = SCAN_HOME_ROUTE, route = TopLevelDestination.SCAN.route) {
                val openScanCard: (String, String) -> Unit = { id, language ->
                    navController.navigate("scan/card/${Uri.encode(id)}/${Uri.encode(language)}")
                }
                composable(SCAN_HOME_ROUTE) {
                    ScanScreen(
                        onOpenCard = openScanCard,
                        onOpenReview = { navController.navigate("review") },
                        onReviewItem = { id -> navController.navigate("review?itemId=$id") },
                        onClose = { navController.closeScan() },
                        onOpenSearch = {
                            navController.closeScan()
                            if (navController.currentDestination?.route != SearchRoutes.HOME) {
                                navController.navigateTopLevel(TopLevelDestination.SEARCH, fresh = true)
                            }
                        },
                        onOpenLanguages = { navController.navigate(LANGUAGES_ROUTE) { launchSingleTop = true } },
                        onOpenCollections = {
                            navController.closeScan()
                            navController.navigateTopLevel(TopLevelDestination.COLLECTIONS)
                        },
                        onOpenSet = { setId ->
                            navController.navigate("scan/set/${Uri.encode(setId)}")
                        },
                    )
                }
                // A milestone is a detour within the current session, including cards opened from its set.
                composable(SCAN_SET_ROUTE) {
                    SetDetailScreen(onBack = { navController.popBackStack() }, onOpenCard = openScanCard)
                }
                composable(SCAN_CARD_ROUTE) {
                    CardDetailScreen(onBack = { navController.popBackStack() })
                }
                composable(
                    REVIEW_ROUTE,
                    arguments = listOf(navArgument(ARG_ITEM_ID) { type = NavType.LongType; defaultValue = -1L }),
                ) { entry ->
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
                        onOpenConsent = { navController.navigate(CONSENT_ROUTE) },
                        requestedItemId = entry.arguments?.getLong(ARG_ITEM_ID)?.takeIf { it > 0 },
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
                        onOpenLanguages = { navController.navigate(LANGUAGES_ROUTE) { launchSingleTop = true } },
                        onBack = { navController.popBackStack() },
                        title = stringResource(R.string.review_find_title),
                    )
                }
            }
            collectionsGraph(
                navController,
                onReview = { navController.navigate("review") },
                onLanguages = { navController.navigate(LANGUAGES_ROUTE) },
                onOpenScan = { navController.navigateTopLevel(TopLevelDestination.SCAN) },
                // "Find a card" promises the search field: Search from its start, not a card opened there before (#249).
                onOpenSearch = { navController.navigateTopLevel(TopLevelDestination.SEARCH, fresh = true) },
            )
            searchGraph(
                navController,
                onOpenLanguages = { navController.navigate(LANGUAGES_ROUTE) { launchSingleTop = true } },
                onOpenScan = { navController.navigateTopLevel(TopLevelDestination.SCAN) },
            )
            navigation(startDestination = SETTINGS_HOME_ROUTE, route = SETTINGS_ROUTE) {
                fun androidx.navigation.NavGraphBuilder.settingsPage(route: String, languages: Boolean) {
                    composable(route) {
                        SettingsScreen(
                            languagesOnly = languages,
                            onOpenGrading = { navController.navigate(GRADING_ROUTE) },
                            onOpenLab = { navController.navigate(if (BuildConfig.BUILD_TYPE == "develop") CAPTURE_ROUTE else LAB_ROUTE) },
                            onOpenCard = { id, lang -> navController.navigate(CollectionsRoutes.card(id, lang)) },
                            onBack = { navController.popBackStack() },
                            onOpenConsent = { navController.navigate(CONSENT_ROUTE) },
                            onOpenContributions = { navController.navigate(CONTRIBUTIONS_ROUTE) },
                            onOpenUsageStatsConsent = { navController.navigate(USAGE_STATS_CONSENT_ROUTE) },
                            onOpenDesignGallery = { navController.navigate(DESIGN_ROUTE) },
                            onOpenLicenses = { navController.navigate(LICENSES_ROUTE) },
                        )
                    }
                }
                settingsPage(SETTINGS_HOME_ROUTE, false)
                settingsPage(LANGUAGES_ROUTE, true)
                composable(CONSENT_ROUTE) { ContributionConsentScreen(onBack = { navController.popBackStack() }) }
                composable(CONTRIBUTIONS_ROUTE) { ContributionsScreen(onBack = { navController.popBackStack() }) }
                composable(USAGE_STATS_CONSENT_ROUTE) { UsageStatsConsentScreen(onBack = { navController.popBackStack() }) }
                if (DebugTools.AVAILABLE) {
                    composable(DESIGN_ROUTE) { DesignGalleryScreen(onBack = { navController.popBackStack() }) }
                    if (BuildConfig.BUILD_TYPE == "develop") {
                        composable(GRADING_ROUTE) {
                            GradingScreen(onBack = { navController.popBackStack() })
                        }
                        composable(CAPTURE_ROUTE) {
                            CaptureLabScreen(
                                onBack = { navController.popBackStack() },
                                onDiagnostics = { navController.navigate(LAB_ROUTE) },
                            )
                        }
                    }
                    composable(LAB_ROUTE) {
                        DetailScaffold(stringResource(R.string.scan_open_lab), onBack = { navController.popBackStack() }) {
                            LabScreen(Modifier.padding(it).consumeWindowInsets(it))
                        }
                    }
                }
                composable(LICENSES_ROUTE) { LicensesScreen(onBack = { navController.popBackStack() }) }
            }
        }
        if (demo) {
            Box(frame) {
                DemoBrand(dark = scanner || (!card && LocalLibraryTools.current.dark), overArt = card)
            }
        }
    }
}

/** The start screens of the Scan and Settings tabs, inside the tab graphs. */
private const val SCAN_CARD_ROUTE = "scan/card/{${CollectionsRoutes.ARG_CARD_ID}}/{${CollectionsRoutes.ARG_LANGUAGE}}"
private const val SCAN_HOME_ROUTE = "scan/home"
private const val SCAN_SET_ROUTE = "scan/set/{${CollectionsRoutes.ARG_SET_ID}}"
private const val SETTINGS_ROUTE = "settings"
private const val LANGUAGES_ROUTE = "settings/languages"
private const val SETTINGS_HOME_ROUTE = "settings/home"

/** Lab tools open from Settings → Developer tools. */
private const val GRADING_ROUTE = "settings/grading"
private const val CAPTURE_ROUTE = "lab/capture"
private const val LAB_ROUTE = "lab"

/** The review queue of unsure scans, opened from the Scan screen's tray. */
private const val REVIEW_ROUTE = "review?itemId={itemId}"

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

/** Consent for the opt-in usage statistics (#263). */
private const val USAGE_STATS_CONSENT_ROUTE = "settings/usage-stats"

/** The Pearl component gallery (#96), a debug-only page reached from Settings for checking the design system. */
private const val DESIGN_ROUTE = "design"

/** Open-source licenses (#136), from About in Settings. */
private const val LICENSES_ROUTE = "settings/licenses"

@Composable
private fun BottomBar(navController: NavHostController) {
    val backStackEntry by navController.currentBackStackEntryAsState()
    val current = backStackEntry?.destination
    if (current?.hierarchy?.any { it.route == SETTINGS_ROUTE || it.route == TopLevelDestination.SCAN.route } == true) return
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
    if (destination == TopLevelDestination.SCAN) {
        navigate(destination.route) {
            launchSingleTop = true
            restoreState = true
        }
        return
    }
    if (fresh) clearBackStack(destination.route)
    navigate(destination.route) {
        popUpTo(graph.findStartDestination().id) { saveState = true }
        launchSingleTop = true
        restoreState = !fresh
    }
}

private fun NavHostController.closeScan() {
    popBackStack(TopLevelDestination.SCAN.route, inclusive = true, saveState = true)
}
