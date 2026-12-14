// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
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
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.components.SectionHeader
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing

private enum class LibraryPage { COLLECTIONS, OWNED, SAVED }

/** Collections lead on launch. The two print lists retain their sorting and swipe order. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun LibraryScreen(
    onOrganize: () -> Unit,
    onOpenSet: (String) -> Unit,
    onOpenCollection: (Long) -> Unit,
    onSearch: () -> Unit,
    onOpenCard: (cardId: String, language: String) -> Unit,
    modifier: Modifier = Modifier,
    onScan: (() -> Unit)? = null,
    model: LibraryModel = libraryModel(),
) {
    val state by model.library.collectAsStateWithLifecycle()
    LaunchedEffect(model) { model.refreshLibrary() }
    val browse = LocalBrowseOrder.current
    var page by rememberSaveable { mutableStateOf(LibraryPage.COLLECTIONS) }
    var creating by rememberSaveable { mutableStateOf(false) }
    var sortName by rememberSaveable { mutableStateOf(LibrarySort.VALUE.name) }
    val sort = LibrarySort.entries.firstOrNull { it.name == sortName } ?: LibrarySort.VALUE
    val title = stringResource(R.string.library_title)
    val listState = rememberLazyListState()

    Column(
        modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .semantics { paneTitle = title },
    ) {
        LibraryHeader(title = null) {
            RoundAction(R.drawable.ic_binder, stringResource(R.string.library_manage), onClick = onOrganize)
            LibraryToolActions()
        }
        val library = state ?: return@Column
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
                    listState.requestScrollToItem(0)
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
                    EmptyHero(onScan = onScan, onSearch = onSearch)
                } else {
                    ValueHero(value, library.change, fan, onOrganize)
                }
            }
            if (!empty || library.saved.isNotEmpty() || overview.collections.isNotEmpty()) {
                stickyHeader(key = "tabs", contentType = "tabs") {
                    LibraryTabs(
                        page = page,
                        ownedCount = overview.totalCopies,
                        savedCount = library.saved.size,
                        sort = sort,
                        onTab = {
                            if (it != page && listState.firstVisibleItemIndex >= 1) listState.requestScrollToItem(1)
                            page = it
                        },
                        onNew = { creating = true },
                        onSort = { sortName = it.name },
                    )
                }
                if (page == LibraryPage.COLLECTIONS) {
                    collectionItems(overview, onOpenSet, onOpenCollection)
                    return@LazyColumn
                }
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
                    LibraryEntry(
                        row,
                        onClick = { open(row) },
                        // Wanted cards aren't in the value, so their prices never say "not in the total".
                        totalCurrency = if (savedTab) null else currency,
                        ownedMark = savedTab,
                        divider = index < rows.lastIndex,
                        modifier = Modifier.animateItem(),
                    )
                }
            }
        }
    }
}

/** Show each binder once, including empty ones, and each set once with the featured set first. */
private fun LazyListScope.collectionItems(
    overview: CollectionsUiState,
    onOpenSet: (String) -> Unit,
    onOpenCollection: (Long) -> Unit,
) {
    if (overview.collections.isNotEmpty()) {
        item(key = "binders") {
            SectionHeader(stringResource(R.string.collections_view_binders), Modifier.padding(horizontal = Spacing.gutter), dense = true)
        }
        customBinderItems(overview, onOpenCollection)
    }
    if (overview.sets.isNotEmpty()) {
        item(key = "sets") {
            SectionHeader(
                stringResource(R.string.collections_sets),
                Modifier.padding(horizontal = Spacing.gutter),
                trailing = pluralStringResource(R.plurals.collections_sets_count, overview.sets.size, overview.sets.size),
                dense = true,
            )
        }
        items(overview.homeSets, key = { "set/${it.completion.setId}" }, contentType = { "set" }) { set ->
            LibrarySetEntry(set) { onOpenSet(set.completion.setId) }
        }
    } else if (overview.collections.isEmpty()) {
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

/** The fan's cards: the most valuable owned prints, one per set first, then the next most valuable. */
private fun fanRows(owned: List<LibraryRow>, currency: String): List<LibraryRow> {
    val byValue = owned.ordered(LibrarySort.VALUE, currency)
    val spread = byValue.distinctBy { it.card.setId }.take(FAN_SIZE)
    return (spread + byValue.filterNot { it in spread }).take(FAN_SIZE).reversed()
}

private const val FAN_SIZE = 3

/**
 * `.summary`: "Collection value", the total and its change, with the fan behind on the right. The value is one button
 * to the full portfolio (sets, binders, history).
 */
@Composable
private fun ValueHero(value: CollectionValue, change: LibraryChange?, fan: List<LibraryRow>, onOrganize: () -> Unit) {
    val partial = value.unpricedCopies > 0 && value.pricedCopies > 0
    val label = stringResource(if (partial) R.string.library_partial else R.string.library_value)
    val market = stringResource(value.source.marketName())
    val basis = stringResource(value.source.valueBasisName())
    val amount = if (value.pricedCopies > 0) Money.format(value.amountMinor, value.currency) else null
    val changeLabel = when (change) {
        is LibraryChange.Amount -> amountChange(change.startMinor, change.endMinor, change.currency, change.since)
        is LibraryChange.Direction -> directionChange(change.trend)
        null -> null
    }
    val period = when (change) {
        is LibraryChange.Amount -> stringResource(R.string.history_range_month)
        is LibraryChange.Direction -> stringResource(R.string.library_seven_days)
        null -> null
    }
    val coverage = if (value.unpricedCopies > 0) {
        pluralStringResource(R.plurals.collections_value_coverage, value.totalCopies, value.pricedCopies, value.totalCopies, market)
    } else {
        basis
    }
    val noPrice = stringResource(R.string.library_no_price)
    val manage = stringResource(R.string.library_manage)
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
                .clickable(role = Role.Button, onClickLabel = manage, onClick = onOrganize)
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
            if (changeLabel != null && period != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                    ChangeMark(changeLabel, pill = true, showText = change is LibraryChange.Amount)
                    Text(period, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
private fun EmptyHero(onScan: (() -> Unit)?, onSearch: () -> Unit) {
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
            stringResource(R.string.library_empty_hint),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = Spacing.sm).widthIn(max = 320.dp),
        )
        Row(
            Modifier.padding(top = Spacing.xl).widthIn(max = 360.dp).fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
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
    sort: LibrarySort,
    onTab: (LibraryPage) -> Unit,
    onNew: () -> Unit,
    onSort: (LibrarySort) -> Unit,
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
                SortMenu(sort, onSort)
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

/** Sort the print list. The menu marks the current order. */
@Composable
private fun SortMenu(sort: LibrarySort, onSort: (LibrarySort) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val by = stringResource(R.string.collections_sort_by)
    val current = stringResource(sort.title)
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
            LibrarySort.entries.forEach { option ->
                val chosen = option == sort
                DropdownMenuItem(
                    text = { Text(stringResource(option.title)) },
                    trailingIcon = if (chosen) {
                        { Icon(painterResource(R.drawable.ic_check), contentDescription = null, modifier = Modifier.size(20.dp)) }
                    } else {
                        null
                    },
                    onClick = {
                        open = false
                        onSort(option)
                    },
                    modifier = Modifier.semantics { selected = chosen },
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
