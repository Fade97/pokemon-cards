// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.appContainer
import de.fabianduerkop.cardindex.data.db.CopyWithCard
import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.data.prices.WeeklyTrend
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.components.LocalVideoDemo
import de.fabianduerkop.cardindex.ui.components.PlaceholderText
import de.fabianduerkop.cardindex.ui.components.SectionHeader
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.demoModalModifier
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing
import kotlinx.coroutines.launch

/**
 * The single Collection home (screen audit, 14 December 2026): the value with its breakdown, then Collections
 * (binders first, then sets with their language filter, pin and weekly change), Owned (prints or every copy record)
 * and Saved (the wishlist). The tab is remembered across starts; prints and copies keep their sorting.
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
internal fun LibraryScreen(
    onOpenSet: (setId: String, languages: Set<String>) -> Unit,
    onOpenCollection: (Long) -> Unit,
    onSearch: () -> Unit,
    onOpenCard: (cardId: String, language: String) -> Unit,
    modifier: Modifier = Modifier,
    onScan: (() -> Unit)? = null,
    onReview: () -> Unit = {},
    onLanguages: () -> Unit,
    model: LibraryModel = libraryModel(),
    collections: CollectionsViewModel = collectionsViewModel(),
) {
    val state by model.library.collectAsStateWithLifecycle()
    val pending by model.pendingReviews.collectAsStateWithLifecycle()
    val sets by collections.state.collectAsStateWithLifecycle()
    val weekly by collections.weeklyChanges.collectAsStateWithLifecycle()
    val portfolio by collections.portfolio.collectAsStateWithLifecycle()
    val recaps by collections.recaps.collectAsStateWithLifecycle()
    val openRecap by collections.recap.collectAsStateWithLifecycle()
    LaunchedEffect(model) { model.refreshLibrary() }
    val browse = LocalBrowseOrder.current
    var page by rememberSaveable { mutableStateOf(libraryPageFor(collections.view.value)) }
    var ownedMode by rememberSaveable { mutableStateOf(OwnedMode.PRINTS) }
    var creating by rememberSaveable { mutableStateOf(false) }
    var breakdown by rememberSaveable { mutableStateOf(false) }
    var sortName by rememberSaveable { mutableStateOf(LibrarySort.VALUE.name) }
    val sort = LibrarySort.entries.firstOrNull { it.name == sortName } ?: LibrarySort.VALUE
    val title = stringResource(R.string.library_title)
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    val copiesShown = page == LibraryPage.OWNED && ownedMode == OwnedMode.COPIES
    // Every copy record, as the former All cards list: created only once Copies is chosen.
    val copies = if (copiesShown) allCopiesModel() else null
    val copyState = copies?.state?.collectAsStateWithLifecycle()?.value
    val copyWeekly = copies?.weeklyChanges?.collectAsStateWithLifecycle()?.value.orEmpty()
    val showTab: (LibraryPage) -> Unit = {
        if (it != page && listState.firstVisibleItemIndex >= 1) listState.requestScrollToItem(1)
        page = it
        collections.showView(it.storedView())
    }
    val resources = LocalContext.current.resources
    val undo = stringResource(R.string.scan_undo)

    Box(
        modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .semantics { paneTitle = title },
    ) {
        Column(Modifier.fillMaxSize()) {
            LibraryHeader(title = null) {
                pendingReviewBadge(pending)?.let { count -> ReviewShortcut(count, onReview) }
                LibraryToolActions()
            }
            val library = state
            if (library == null) {
                LoadingNote()
                return@Column
            }
            val overview = library.overview
            val value = requireNotNull(overview.value)
            val currency = value.currency
            val savedTab = page == LibraryPage.SAVED
            val rows = remember(library, page, sort) {
                when (page) {
                    LibraryPage.COLLECTIONS -> emptyList()
                    LibraryPage.OWNED -> library.owned.ordered(sort, currency)
                    LibraryPage.SAVED -> library.saved.ordered(sort, currency)
                }
            }
            val fan = remember(library) { fanRows(library.owned, currency) }
            val open: (LibraryRow) -> Unit = { row ->
                browse.cards = rows.map { it.card.key }
                onOpenCard(row.card.id, row.card.language)
            }
            val empty = library.owned.isEmpty()

            if (creating) {
                CollectionSheet(
                    initial = null,
                    takenNames = overview.collections.mapTo(HashSet()) { binderNameKey(it.name) },
                    onDismiss = { creating = false },
                    onSave = { name, description, _ ->
                        model.createCollection(name, description)
                        creating = false
                        // A new binder lives under Collections, where binders come first.
                        showTab(LibraryPage.COLLECTIONS)
                    },
                )
            }

            LazyColumn(
                Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)),
                state = listState,
                contentPadding = PaddingValues(bottom = Spacing.lg),
            ) {
                item(key = "hero", contentType = "hero") {
                    if (empty) {
                        EmptyHero(onScan, onSearch, onLanguages)
                    } else {
                        Column {
                            ValueHero(value, library.change, fan, onOpen = { breakdown = true })
                            // Ready recaps (#175) wait here, in the same item, so the tabs keep their index.
                            recaps.forEach { entry -> RecapRow(entry, onClick = { collections.showRecap(entry.period) }) }
                        }
                    }
                }
                // Always shown, so a binder can be created and Saved opened before the first card.
                stickyHeader(key = "tabs", contentType = "tabs") {
                    LibraryTabs(
                        page = page,
                        ownedCount = overview.totalCopies,
                        savedCount = library.saved.size,
                        onTab = showTab,
                        onNew = { creating = true },
                        sort = {
                            if (copiesShown && copies != null) {
                                SortMenu(CopySort.entries.map { it.title() }, CopySort.entries.indexOf(copyState?.sort ?: CopySort.VALUE)) {
                                    copies.setSort(CopySort.entries[it])
                                }
                            } else {
                                SortMenu(LibrarySort.entries.map { it.title }, sort.ordinal) { sortName = LibrarySort.entries[it].name }
                            }
                        },
                    )
                }
                when (page) {
                    LibraryPage.COLLECTIONS -> collectionItems(
                        binders = overview,
                        sets = sets,
                        weekly = weekly,
                        onToggleLanguage = collections::toggleLanguage,
                        onJumpToSets = { index -> scope.launch { listState.animateScrollToItem(index) } },
                        onOpenSet = { onOpenSet(it, sets.selectedLanguages) },
                        onOpenCollection = onOpenCollection,
                    )
                    LibraryPage.OWNED -> {
                        if (!empty) {
                            item(key = "owned-mode", contentType = "owned-mode") {
                                OwnedModeSwitch(ownedMode, prints = library.owned.size, copies = overview.totalCopies) { ownedMode = it }
                            }
                        }
                        if (copiesShown && !empty) {
                            copyItems(copyState, copyWeekly) { item ->
                                browse.cards = copyState?.copies.orEmpty().map { it.card.key }.distinct()
                                onOpenCard(item.card.id, item.card.language)
                            }
                        }
                    }
                    LibraryPage.SAVED -> if (rows.isNotEmpty()) {
                        item(key = "saved-intro", contentType = "saved-intro") { SavedIntro(onSearch) }
                    }
                }
                if (page == LibraryPage.COLLECTIONS || (copiesShown && !empty)) return@LazyColumn
                if (rows.isEmpty()) {
                    item(key = "none-$savedTab", contentType = "none") {
                        if (savedTab) {
                            ListNote(stringResource(R.string.wishlist_empty), stringResource(R.string.wishlist_find), onSearch)
                        } else {
                            ListNote(stringResource(R.string.library_empty_hint), stringResource(R.string.nav_search), onSearch)
                        }
                    }
                }
                itemsIndexed(rows, key = { _, row -> "${if (savedTab) "s" else "o"}/${row.card.id}/${row.card.language}" }) { index, row ->
                    if (savedTab) {
                        SavedEntry(
                            row,
                            onClick = { open(row) },
                            onRemove = {
                                model.removeSaved(row.card)
                                scope.launch {
                                    val result = snackbar.showSnackbar(
                                        resources.getString(R.string.library_saved_removed, row.card.name),
                                        actionLabel = undo,
                                        duration = SnackbarDuration.Short,
                                    )
                                    if (result == SnackbarResult.ActionPerformed) model.restoreSaved(row.card)
                                }
                            },
                            divider = index < rows.lastIndex,
                            modifier = Modifier.animateItem(),
                        )
                    } else {
                        LibraryEntry(
                            row,
                            onClick = { open(row) },
                            totalCurrency = currency,
                            divider = index < rows.lastIndex,
                            modifier = Modifier.animateItem(),
                        )
                    }
                }
            }

            if (breakdown) {
                ModalBottomSheet(
                    modifier = demoModalModifier(),
                    onDismissRequest = { breakdown = false },
                    sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                ) {
                    ValueBreakdown(
                        state = sets,
                        portfolio = portfolio,
                        sharedCopies = library.sharedCopies,
                        recaps = recaps,
                        onPortfolioRange = collections::setPortfolioRange,
                        onOpenCopies = {
                            breakdown = false
                            ownedMode = OwnedMode.COPIES
                            showTab(LibraryPage.OWNED)
                        },
                        onOpenRecap = {
                            breakdown = false
                            collections.showRecap(it.period)
                        },
                    )
                }
            }
        }
        SnackbarHost(
            snackbar,
            Modifier
                .align(Alignment.BottomCenter)
                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)),
        )
    }

    openRecap?.let { recap ->
        ModalBottomSheet(
            modifier = demoModalModifier(),
            onDismissRequest = collections::closeRecap,
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        ) {
            RecapSheet(recap, onDone = collections::closeRecap)
        }
    }
}

/** Every copy record across the collection, via the All cards list's view model and its sorting. */
@Composable
private fun allCopiesModel(): CollectionDetailViewModel = viewModel(
    key = "library-copies",
    factory = containerViewModelFactory { container, _ ->
        CollectionDetailViewModel(
            container.collections,
            container.prices,
            container.primaryPriceSource,
            SavedStateHandle(mapOf(CollectionsRoutes.ARG_COLLECTION_ID to CollectionsRoutes.ALL_CARDS.toString())),
            container.priceHistory,
            container.entitlements.isPro,
            photos = container.ownPhotos,
        )
    },
)

private fun CopySort.title(): Int = when (this) {
    CopySort.VALUE -> R.string.collections_sort_value
    CopySort.NUMBER -> R.string.collections_sort_number
    CopySort.NEWEST -> R.string.collections_sort_newest
}

/** Owned → Copies: one row per copy record with quantity, finish, edition, condition, grade, value and weekly change. */
private fun LazyListScope.copyItems(
    state: CollectionDetailUiState?,
    weekly: Map<Long, WeeklyTrend>,
    onOpen: (CopyWithCard) -> Unit,
) {
    if (state == null || state.loading) return
    items(state.copies, key = { "copy/${it.copy.id}" }, contentType = { "copy" }) { item ->
        CopyRow(
            item = item,
            memberships = emptyList(),
            showCard = true,
            shownLanguage = item.card.language,
            onClick = { onOpen(item) },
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

/** Prints or Copies, each with its count in its own unit. */
@Composable
private fun OwnedModeSwitch(mode: OwnedMode, prints: Int, copies: Int, onMode: (OwnedMode) -> Unit) {
    ViewSwitch(
        labels = listOf(
            "${stringResource(R.string.library_prints)} · $prints",
            "${stringResource(R.string.library_copies)} · $copies",
        ),
        selectedIndex = mode.ordinal,
        onSelect = { onMode(OwnedMode.entries[it]) },
        modifier = Modifier.padding(horizontal = Spacing.gutter).padding(top = Spacing.sm),
    )
}

/**
 * Collections tab: binders first (each valued on its own), then the sets in the chosen languages, the pinned or most
 * valuable one first, each with its weekly change. A long binder list offers a jump to the sets.
 */
private fun LazyListScope.collectionItems(
    binders: CollectionsUiState,
    sets: CollectionsUiState,
    weekly: Map<String, WeeklyTrend>,
    onToggleLanguage: (String?) -> Unit,
    onJumpToSets: (index: Int) -> Unit,
    onOpenSet: (String) -> Unit,
    onOpenCollection: (Long) -> Unit,
) {
    if (binders.collections.isNotEmpty()) {
        // hero, tabs, this header, then one item per binder: the sets header follows them.
        val setsIndex = 3 + binders.collections.size
        val jump: (@Composable RowScope.() -> Unit)? = if (binders.collections.size >= JUMP_MIN_BINDERS && sets.sets.isNotEmpty()) {
            { TextAction(stringResource(R.string.library_jump_sets), onClick = { onJumpToSets(setsIndex) }) }
        } else {
            null
        }
        item(key = "binders") {
            SectionHeader(
                stringResource(R.string.collections_view_binders),
                Modifier.padding(horizontal = Spacing.gutter),
                dense = true,
                action = jump,
            )
        }
        customBinderItems(binders, onOpenCollection)
    }
    if (sets.sets.isNotEmpty() || sets.selectedLanguages.isNotEmpty()) {
        item(key = "sets") {
            SectionHeader(
                stringResource(R.string.collections_sets),
                Modifier.padding(horizontal = Spacing.gutter),
                trailing = pluralStringResource(R.plurals.collections_sets_count, sets.sets.size, sets.sets.size),
                dense = true,
            )
        }
        if (sets.languages.size > 1) {
            item(key = "languages") {
                LanguageChips(sets.languages, sets.selectedLanguages, onToggleLanguage, Modifier.padding(bottom = Spacing.sm))
            }
        }
        if (sets.sets.isEmpty()) {
            item(key = "no-sets-in-language") {
                PlaceholderText(
                    stringResource(R.string.collections_no_sets_in_language),
                    Modifier.padding(horizontal = Spacing.gutter, vertical = Spacing.md),
                )
            }
        }
        items(sets.homeSets, key = { "set/${it.completion.setId}" }, contentType = { "set" }) { set ->
            val id = set.completion.setId
            LibrarySetEntry(
                set,
                onClick = { onOpenSet(id) },
                change = weekly[id],
                pinned = sets.featuredPinned && id == sets.featured?.completion?.setId,
            )
        }
    } else if (binders.collections.isEmpty()) {
        item(key = "no-collections") {
            Text(
                stringResource(R.string.library_no_collections),
                Modifier.padding(Spacing.gutter),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** From this many binders on, the binder header offers a jump to the sets below them. */
private const val JUMP_MIN_BINDERS = 4

/** Pending scans on the home, in place of the camera: "2 scans to check" opens Review. Shown only while any wait. */
@Composable
private fun ReviewShortcut(count: Int, onReview: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(21.dp)
    val label = pluralStringResource(R.plurals.library_review_pending, count, count)
    val compact = LocalVideoDemo.current
    Row(
        Modifier
            .minimumInteractiveComponentSize()
            .heightIn(min = 42.dp)
            .focusRing(shape)
            .clip(shape)
            .background(colors.secondaryContainer)
            .clickable(role = Role.Button, onClick = onReview)
            .padding(horizontal = if (compact) Spacing.sm else 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            if (compact) count.toString() else label,
            modifier = if (compact) Modifier.clearAndSetSemantics { contentDescription = label } else Modifier,
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight(690)),
            color = colors.onSecondaryContainer,
            maxLines = 1,
        )
    }
}

/** Until the first data arrives: a quiet spinner, said once to TalkBack. */
@Composable
private fun LoadingNote() {
    val label = stringResource(R.string.library_loading)
    Box(
        Modifier.fillMaxWidth().padding(top = 96.dp).semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 3.dp)
    }
}

/** The fan's cards: the most valuable owned prints, one per set first, then the next most valuable. */
private fun fanRows(owned: List<LibraryRow>, currency: String): List<LibraryRow> {
    val byValue = owned.ordered(LibrarySort.VALUE, currency)
    val spread = byValue.distinctBy { it.card.setId }.take(FAN_SIZE)
    return (spread + byValue.filterNot { it in spread }).take(FAN_SIZE).reversed()
}

private const val FAN_SIZE = 3

/**
 * `.summary`: "Collection value", the total and its change, with the fan behind on the right. The value is one button
 * to its breakdown (market, coverage, Pro portfolio, binder overlap, recaps).
 */
@Composable
private fun ValueHero(value: CollectionValue, change: LibraryChange?, fan: List<LibraryRow>, onOpen: () -> Unit) {
    val partial = value.unpricedCopies > 0 && value.pricedCopies > 0
    val label = stringResource(if (partial) R.string.library_partial else R.string.library_value)
    val market = stringResource(value.source.marketName())
    val basis = stringResource(value.source.valueBasisName())
    val amount = if (value.pricedCopies > 0) Money.format(value.amountMinor, value.currency) else null
    val changeLabel = when (change) {
        is LibraryChange.Amount -> amountChange(change.startMinor, change.endMinor, change.currency, change.since)
        is LibraryChange.Week -> weeklyLabel(change.trend)
        null -> null
    }
    val coverage = if (value.unpricedCopies > 0) {
        pluralStringResource(R.plurals.collections_value_coverage, value.totalCopies, value.pricedCopies, value.totalCopies, market)
    } else {
        basis
    }
    val noPrice = stringResource(R.string.library_no_price)
    val openLabel = stringResource(R.string.library_value_open)
    val spoken = listOfNotNull(label, amount ?: noPrice, changeLabel?.spoken, coverage).joinToString(", ")
    val showFan = fan.isNotEmpty() && !libraryNarrow()

    BoxWithConstraints(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 10.dp)) {
        if (showFan) {
            CardFan(
                fan.size,
                Modifier
                    .align(Alignment.TopEnd)
                    .padding(end = maxWidth * 0.05f, top = 0.dp)
                    .width(maxWidth * 0.37f)
                    .height(122.dp),
            ) { index, cardModifier -> FanCard(fan[index], cardModifier) }
        }
        Column(
            Modifier
                .padding(start = Spacing.gutter - 6.dp, end = if (showFan) maxWidth * 0.38f else Spacing.gutter)
                .focusRing(MaterialTheme.shapes.medium)
                .clip(MaterialTheme.shapes.medium)
                .clickable(role = Role.Button, onClickLabel = openLabel, onClick = onOpen)
                .clearAndSetSemantics { contentDescription = spoken }
                .padding(horizontal = 6.dp, vertical = 8.dp),
        ) {
            Text(
                label,
                style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.sp, fontWeight = FontWeight(610), letterSpacing = (-0.02).em),
            )
            val totalStyle = MaterialTheme.typography.displayMedium.merge(MoneyStyle).copy(fontSize = 37.sp, lineHeight = 46.sp)
            if (amount != null) {
                Text(
                    amount,
                    style = totalStyle,
                    maxLines = 1,
                    softWrap = false,
                    // A five-figure collection in a wide currency shrinks to one line rather than breaking.
                    autoSize = TextAutoSize.StepBased(minFontSize = with(LocalDensity.current) { 22.dp.toSp() }, maxFontSize = 37.sp),
                    modifier = Modifier.padding(top = 3.dp, bottom = 6.dp),
                )
            } else {
                Text(
                    noPrice,
                    style = MaterialTheme.typography.headlineSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 6.dp, bottom = 8.dp),
                )
            }
            if (changeLabel != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    ChangeMark(changeLabel, pill = true)
                    if (change is LibraryChange.Amount) {
                        Text(stringResource(R.string.history_range_month), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            Text(
                coverage,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = Spacing.sm),
            )
        }
    }
}

/**
 * The first impression before any card: three Foilark card backs fanned out, a title and the two ways to add a card.
 * Scanning is the primary way; looking a card up by name or number the other.
 */
@Composable
private fun EmptyHero(onScan: (() -> Unit)?, onSearch: () -> Unit, onLanguages: () -> Unit) {
    val packs = LocalContext.current.appContainer.packs
    val installed by packs.installed.collectAsStateWithLifecycle()
    val wanted by packs.wantedFlow.collectAsStateWithLifecycle()
    val setup = installed.isEmpty && wanted.isEmpty()
    Column(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.gutter).padding(top = Spacing.xl, bottom = Spacing.xxl),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        CardFan(
            3,
            Modifier.widthIn(max = 260.dp).fillMaxWidth(0.62f).height(178.dp),
            cardWidth = 0.5f,
        ) { _, cardModifier -> FoilarkCardBack(cardModifier) }
        Text(
            stringResource(R.string.library_empty),
            style = MaterialTheme.typography.headlineMedium.copy(fontWeight = FontWeight(760), letterSpacing = (-0.04).em),
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = Spacing.xl).semantics { heading() },
        )
        Text(
            stringResource(if (setup) R.string.dev_first_pack else R.string.library_empty_hint),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = Spacing.sm).widthIn(max = 320.dp),
        )
        Row(
            Modifier.padding(top = Spacing.xl).widthIn(max = 360.dp).fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (setup) {
                PillButton(R.drawable.ic_on_device, stringResource(R.string.scan_open_languages), true, onLanguages, Modifier.weight(1f))
                return@Row
            }
            if (onScan != null) {
                PillButton(
                    R.drawable.ic_nav_scan,
                    stringResource(R.string.nav_scan),
                    primary = true,
                    onClick = onScan,
                    modifier = Modifier.weight(1f),
                )
            }
            PillButton(
                R.drawable.ic_nav_search,
                stringResource(R.string.wishlist_find),
                primary = onScan == null,
                onClick = onSearch,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

/** `.primary` (ink) and `.secondary` (tint) buttons of the study: 50 dp, 16 dp corners. */
@Composable
private fun PillButton(icon: Int, text: String, primary: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.medium
    Row(
        modifier
            .heightIn(min = 50.dp)
            .focusRing(shape)
            .clip(shape)
            .background(if (primary) colors.primary else colors.surfaceContainer)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 13.dp, vertical = Spacing.sm),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val content = if (primary) colors.onPrimary else colors.onSurface
        Icon(painterResource(icon), contentDescription = null, tint = content, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(7.dp))
        Text(
            text,
            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight(690)),
            color = content,
            textAlign = TextAlign.Center,
        )
    }
}

/** Keep New or Sort reachable even when large text makes the tabs scroll horizontally. */
@Composable
private fun LibraryTabs(
    page: LibraryPage,
    ownedCount: Int,
    savedCount: Int,
    onTab: (LibraryPage) -> Unit,
    onNew: () -> Unit,
    sort: @Composable () -> Unit,
) {
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).padding(horizontal = Spacing.gutter)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier.weight(1f).horizontalScroll(rememberScrollState()).selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(if (libraryNarrow()) 12.dp else 18.dp),
            ) {
                LibraryTab(stringResource(R.string.nav_collections), null, page == LibraryPage.COLLECTIONS) {
                    onTab(LibraryPage.COLLECTIONS)
                }
                LibraryTab(stringResource(R.string.library_owned), ownedCount, page == LibraryPage.OWNED) { onTab(LibraryPage.OWNED) }
                LibraryTab(stringResource(R.string.library_saved), savedCount, page == LibraryPage.SAVED) { onTab(LibraryPage.SAVED) }
            }
            if (page == LibraryPage.COLLECTIONS) {
                IconButton(onClick = onNew) {
                    Icon(painterResource(R.drawable.ic_add), stringResource(R.string.collections_new_description))
                }
            } else {
                sort()
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}

@Composable
private fun LibraryTab(text: String, count: Int?, selected: Boolean, onClick: () -> Unit) {
    val coral = LumifoilTheme.colors.mark
    val colors = MaterialTheme.colorScheme
    Row(
        Modifier
            .heightIn(min = Spacing.touchTarget)
            .focusRing(RoundedCornerShape(6.dp), gap = (-2).dp)
            .clickable(role = Role.Tab, onClick = onClick)
            .semantics(mergeDescendants = true) {
                this.selected = selected
                role = Role.Tab
            }
            .drawBehind {
                if (selected) {
                    val height = 3.dp.toPx()
                    drawRoundRect(
                        coral,
                        topLeft = Offset(0f, size.height - height + 1.dp.toPx()),
                        size = Size(size.width, height),
                        cornerRadius = CornerRadius(2.dp.toPx()),
                    )
                }
            }
            .padding(vertical = Spacing.sm),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Text(
            text,
            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight(640)),
            color = if (selected) colors.onSurface else colors.onSurfaceVariant,
        )
        if (count != null && !libraryNarrow()) CountChip(count)
    }
}

/** Sort the print or copy list: [titles] in menu order, [selected] marked. */
@Composable
private fun SortMenu(titles: List<Int>, selected: Int, onSort: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val by = stringResource(R.string.collections_sort_by)
    val current = stringResource(titles[selected])
    Box {
        Row(
            Modifier
                .widthIn(min = Spacing.touchTarget)
                .heightIn(min = Spacing.touchTarget)
                .focusRing(RoundedCornerShape(8.dp), gap = (-2).dp)
                .clip(RoundedCornerShape(8.dp))
                .clickable(role = Role.DropdownList, onClickLabel = by) { open = true }
                .semantics(mergeDescendants = true) {
                    contentDescription = by
                    stateDescription = current
                }
                .padding(horizontal = Spacing.xs),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Icon(painterResource(R.drawable.ic_sort), contentDescription = null, modifier = Modifier.size(20.dp))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }, shape = MaterialTheme.shapes.medium) {
            titles.forEachIndexed { index, title ->
                val chosen = index == selected
                DropdownMenuItem(
                    text = { Text(stringResource(title)) },
                    trailingIcon = if (chosen) {
                        { Icon(painterResource(R.drawable.ic_check), contentDescription = null, modifier = Modifier.size(20.dp)) }
                    } else {
                        null
                    },
                    onClick = {
                        open = false
                        onSort(index)
                    },
                    modifier = Modifier.semantics { this.selected = chosen },
                )
            }
        }
    }
}

/** An empty tab: what belongs here and the way to get it. */
@Composable
private fun ListNote(text: String, action: String, onAction: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.gutter, vertical = 44.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 320.dp),
        )
        PillButton(R.drawable.ic_nav_search, action, primary = false, onClick = onAction, modifier = Modifier.padding(top = Spacing.lg))
    }
}
