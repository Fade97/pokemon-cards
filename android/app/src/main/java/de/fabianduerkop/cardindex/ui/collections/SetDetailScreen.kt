// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.data.collections.Milestone
import de.fabianduerkop.cardindex.data.collections.Milestones
import de.fabianduerkop.cardindex.data.collections.SetDetail
import de.fabianduerkop.cardindex.data.collections.SetSlot
import de.fabianduerkop.cardindex.data.collections.numberKey
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.components.CardImage
import de.fabianduerkop.cardindex.ui.components.JoinedText
import de.fabianduerkop.cardindex.ui.components.ChoiceChip
import de.fabianduerkop.cardindex.ui.components.MenuChip
import de.fabianduerkop.cardindex.ui.components.CompletionBar
import de.fabianduerkop.cardindex.ui.components.DetailScaffold
import de.fabianduerkop.cardindex.ui.components.PlaceholderText
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.demoModalModifier
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.components.numberOverTotal
import de.fabianduerkop.cardindex.ui.components.padCollectorNumber
import de.fabianduerkop.cardindex.ui.components.rememberReducedMotion
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing
import java.time.Instant
import java.time.ZoneId

/**
 * Set detail (ADR 0010, Pearl in ADR 0014): the set as a grid with one slot per number. Compact shows numbered
 * slots, owned solid and missing hollow; Cards shows small card images, missing ones grey and outlined in place.
 * A missing slot opens a bar at the bottom instead of a new screen, so the user can scan the grid quickly.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SetDetailScreen(
    onBack: () -> Unit,
    onOpenCard: (cardId: String, language: String) -> Unit,
    viewModel: SetDetailViewModel = viewModel(
        factory = containerViewModelFactory { container, saved ->
            SetDetailViewModel(
                container.collections,
                container.ownPhotos,
                container.prices,
                container.primaryPriceSource,
                saved,
                pinnedSet = container.settings.featuredSetFlow,
                pinSet = { container.settings.featuredSet = it },
                pastLegendVisits = container.settings.setLegendVisits,
                recordLegendVisit = { container.settings.setLegendVisits += 1 },
                celebrate = container.milestones::celebrate,
                lastVisit = saved.get<String>(CollectionsRoutes.ARG_SET_ID)?.let(container.settings::setVisitedAt),
                recordVisit = { at -> saved.get<String>(CollectionsRoutes.ARG_SET_ID)?.let { container.settings.markSetVisited(it, at) } },
            )
        },
    ),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val detail = state.detail
    var selectedKey by rememberSaveable { mutableStateOf<String?>(null) }
    // Only a slot the grid shows can be selected: a filter that hides it closes its bar (#250).
    val selected = detail?.slots?.filteredBy(state.filter)?.firstOrNull { it.localId == selectedKey }
    LaunchedEffect(detail != null && selected == null) {
        if (detail != null && selected == null) selectedKey = null
    }
    val milestone by viewModel.milestone.collectAsStateWithLifecycle()
    val newSlots by viewModel.newSlots.collectAsStateWithLifecycle()
    var sharing by rememberSaveable { mutableStateOf(false) }
    // Back closes the missing-card bar first, then leaves the set (#101).
    BackHandler(enabled = selected != null) { selectedKey = null }

    DetailScaffold(
        title = detail?.set?.name.orEmpty(),
        onBack = onBack,
        actions = {
            if (detail != null) {
                TextAction(
                    text = stringResource(R.string.set_share_action),
                    onClick = { sharing = true },
                    contentDescription = stringResource(R.string.set_share_action_description),
                )
                TextAction(
                    text = stringResource(if (state.pinned) R.string.collections_unpin_set else R.string.collections_pin_set),
                    onClick = viewModel::togglePinned,
                    // The bar pads its actions by 4 dp; this puts the word's end on the 20 dp gutter (#218).
                    modifier = Modifier.padding(end = Spacing.xs),
                    contentDescription = stringResource(
                        if (state.pinned) R.string.collections_unpin_set_description else R.string.collections_pin_set_description,
                    ),
                )
            }
        },
        bottomBar = {
            if (selected != null) {
                MissingSlotBar(
                    slot = selected,
                    printedTotal = detail.set.printedTotal,
                    onOpen = selected.card?.let { card -> { onOpenCard(card.id, card.language) } },
                    onClose = { selectedKey = null },
                )
            }
        },
    ) { padding ->
        if (sharing && detail != null) {
            ModalBottomSheet(
                modifier = demoModalModifier(),
                onDismissRequest = { sharing = false },
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            ) {
                // The set as the screen shows it now: its chosen languages, or all of them.
                val languages = languageChipLabel(detail.languages, state.selectedLanguages)
                    ?: detail.languages.joinToString(", ") { it.uppercase() }.ifEmpty { null }
                SetShareSheet(
                    SetShare.build(
                        detail,
                        languages,
                        state.wantedNumbers,
                        languageCodes = state.selectedLanguages.ifEmpty { detail.languages.toSet() }.sorted(),
                    ),
                    onDone = { sharing = false },
                )
            }
        }
        when {
            state.loading -> Unit
            detail == null -> PlaceholderText(
                stringResource(R.string.collections_set_unknown),
                Modifier.padding(padding).padding(ScreenPadding),
            )
            else -> SetGrid(
                state = state,
                detail = detail,
                padding = padding,
                selectedKey = selectedKey,
                milestone = milestone,
                newSlots = newSlots,
                onShare = { sharing = true },
                onDismissMilestone = viewModel::dismissMilestone,
                onToggleLanguage = viewModel::toggleLanguage,
                onMode = viewModel::setMode,
                onFilter = viewModel::setFilter,
                onToggleLegend = viewModel::toggleLegend,
                onSlot = { slot ->
                    val card = slot.card
                    if (slot.owned && card != null) {
                        selectedKey = null
                        onOpenCard(card.id, card.language)
                    } else {
                        selectedKey = slot.localId
                    }
                },
            )
        }
    }
}

@Composable
private fun SetGrid(
    state: SetDetailUiState,
    detail: SetDetail,
    padding: PaddingValues,
    selectedKey: String?,
    milestone: Milestone?,
    newSlots: Set<String>,
    onShare: () -> Unit,
    onDismissMilestone: () -> Unit,
    onToggleLanguage: (String?) -> Unit,
    onMode: (SetViewMode) -> Unit,
    onFilter: (SlotFilter) -> Unit,
    onToggleLegend: () -> Unit,
    onSlot: (SetSlot) -> Unit,
) {
    // Filters and grid list every slot (buildSetSlots), secret rares included; the header counts the base set (#132).
    val shown = detail.slots.filteredBy(state.filter)
    val reducedMotion = rememberReducedMotion()
    val pulsed = remember { HashSet<String>() }
    val compact = state.mode == SetViewMode.COMPACT
    var languageSheet by rememberSaveable { mutableStateOf(false) }
    if (languageSheet) {
        LanguageSheet(detail.languages, state.selectedLanguages, onToggleLanguage, onDismiss = { languageSheet = false })
    }
    LazyVerticalGrid(
        columns = if (compact) GridCells.Adaptive(CompactSlotMin) else GridCells.Adaptive(CardSlotMin),
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = ScreenPadding,
            end = ScreenPadding,
            top = padding.calculateTopPadding(),
            bottom = padding.calculateBottomPadding() + Spacing.lg,
        ),
        horizontalArrangement = Arrangement.spacedBy(if (compact) Spacing.xs else Spacing.sm),
        verticalArrangement = Arrangement.spacedBy(if (compact) Spacing.xs else Spacing.md),
    ) {
        // One header with its own spacing: the grid's row gap differs between Compact and Cards, and as separate grid
        // items the filters moved under the thumb when the view toggle was tapped (#218).
        header {
            // The header-to-grid gap is the same in both views: Compact's tighter row gap is made up below it (#221).
            Column(
                verticalArrangement = Arrangement.spacedBy(Spacing.sm),
                modifier = Modifier.padding(bottom = if (compact) Spacing.md - Spacing.xs else 0.dp),
            ) {
                milestone?.let { reached -> MilestoneBanner(reached, onShare = onShare, onDismiss = onDismissMilestone) }
                SetHeader(detail, state.selectedLanguages, state.value, state.priceDate, state.source)
                FilterRow(
                    state = state,
                    detail = detail,
                    onFilter = onFilter,
                    onLanguages = { languageSheet = true },
                    onMode = onMode,
                    onToggleLegend = onToggleLegend,
                )
                if (state.legendShown) {
                    ChecklistLegend(
                        stringResource(if (compact) R.string.collections_legend_compact else R.string.collections_legend_cards),
                        Modifier.padding(bottom = Spacing.sm),
                    )
                }
            }
        }
        if (shown.isEmpty() && state.filter != SlotFilter.ALL) {
            // A filter with no slot says so instead of leaving an empty grid (#250).
            header {
                Text(
                    stringResource(
                        if (state.filter == SlotFilter.OWNED) R.string.collections_filter_owned_empty else R.string.collections_filter_missing_empty,
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(vertical = Spacing.lg),
                )
            }
        }
        items(shown, key = { it.localId }) { slot ->
            // A slot filled since the last visit pulses once (#169), not again when it scrolls back into view.
            val key = numberKey(slot.localId)
            val pulse = slot.owned && key in newSlots && !reducedMotion && pulsed.add(key)
            PulseOnce(pulse) {
                if (compact) {
                    CompactSlot(slot, detail.set.printedTotal, selected = slot.localId == selectedKey, onClick = { onSlot(slot) })
                } else {
                    CardSlot(slot, detail.set.printedTotal, state.photos, selected = slot.localId == selectedKey, onClick = { onSlot(slot) })
                }
            }
        }
    }
}

/** An icon button's space around its 24 dp icon: (48 − 24) / 2. */
private val IconInset = 12.dp

/** Smallest compact slot: five across on a 360 dp phone, and never under the 48 dp touch height. */
private val CompactSlotMin = 56.dp
private val CardSlotMin = 76.dp

private fun LazyGridScope.header(content: @Composable () -> Unit) {
    item(span = { GridItemSpan(maxLineSpan) }, contentType = "header") { content() }
}

/**
 * The set's count as the strongest type (ADR 0010), its series and languages above, the value with its source at the
 * end, and the completion bar. All from the same slots as the checklist: with secret rares the count and bar cover
 * every slot ("5/207 collected") and "Main 0/165 · Secret 5/42" splits it; without, they cover the printed total.
 */
@Composable
private fun SetHeader(
    detail: SetDetail,
    selectedLanguages: Set<String>,
    value: CollectionValue?,
    priceDate: Instant?,
    source: PriceSource,
) {
    val languages = selectedLanguages.ifEmpty { detail.languages.toSet() }.sorted()
    val progress = detail.progress
    val languageLabel = if (selectedLanguages.isEmpty() && languages.size != 1) {
        stringResource(R.string.collections_all_languages)
    } else {
        stringResource(R.string.collections_languages_label, languageList(languages, stringResource(R.string.collections_and)))
    }
    Column(Modifier.padding(top = Spacing.sm, bottom = Spacing.md)) {
        JoinedText(
            listOfNotNull(detail.set.series.takeIf { it.isNotBlank() }, languageLabel),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        // Leads with every distinct slot owned against every slot ("5/207 collected"), so owning only secret rares
        // never reads as no progress; main and secret follow on one quieter line (screen audit, #132, #169).
        val secretTotal = detail.slots.count { isSecretNumber(it.localId, progress.printedTotal) }
        val owned = detail.ownedNumbers
        val total = detail.slots.size
        val split = secretTotal > 0 && progress.printedTotal > 0
        val description = if (split) {
            stringResource(R.string.collections_progress_description, owned, total) + ", " +
                stringResource(R.string.set_main_secret_description, progress.base, progress.printedTotal, progress.secret, secretTotal)
        } else {
            progressDescription(progress)
        }
        val counts: @Composable (Modifier) -> Unit = { modifier ->
            Column(modifier) {
                Text(
                    text = if (split) {
                        buildAnnotatedString {
                            append(progressText(owned, total))
                            withStyle(
                                SpanStyle(
                                    fontSize = MaterialTheme.typography.titleMedium.fontSize,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                ),
                            ) { append(" " + stringResource(R.string.set_collected)) }
                        }
                    } else {
                        progressText(progress.base, progress.printedTotal)
                    },
                    style = MaterialTheme.typography.displayMedium,
                    modifier = Modifier.semantics { contentDescription = description },
                )
                val secretLine = if (split) {
                    stringResource(R.string.set_main_secret, progress.base, progress.printedTotal, progress.secret, secretTotal)
                } else {
                    secretText(progress)
                }
                secretLine?.let {
                    // Part of the count's spoken description above.
                    Text(
                        it,
                        // Quieter than the count it explains, like the series line above (#221).
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.clearAndSetSemantics {},
                    )
                }
            }
        }
        val price: @Composable (Modifier, Boolean) -> Unit = { modifier, stacked ->
            val align = if (stacked) TextAlign.Start else TextAlign.End
            val priced = value?.takeIf { it.amountMinor > 0 }
            if (priced != null) {
                Column(
                    horizontalAlignment = if (stacked) Alignment.Start else Alignment.End,
                    modifier = modifier.padding(top = Spacing.xs),
                ) {
                    // Above a partial sum, so it never reads as the set's whole worth, as on Collections (#221).
                    if (priced.unpricedCopies > 0) {
                        Text(
                            stringResource(R.string.collections_priced_copies),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = align,
                        )
                    }
                    Text(Money.format(priced.amountMinor, priced.currency), style = MaterialTheme.typography.titleMedium)
                    // "TCGplayer, Nov 20, 2026", the same short form as the set's row and cover on Collections, and how
                    // many copies it covers when not all (#176, #218). The date never splits.
                    // Its oldest price once it sums more than one copy, as on Collections (#250).
                    // The calendar date never splits; "oldest price" may wrap before it (#250).
                    val date = priceDate?.let { d ->
                        val day = formatDate(d.atZone(ZoneId.systemDefault()).toLocalDate()).replace(' ', '\u00A0')
                        if (priced.pricedCopies > 1) stringResource(R.string.price_oldest_short, day) else day
                    }
                    val coverage = if (priced.unpricedCopies > 0) {
                        pluralStringResource(R.plurals.collections_set_value_coverage, priced.totalCopies, priced.pricedCopies, priced.totalCopies)
                    } else {
                        null
                    }
                    // Market and date on one line while they fit, else on two, never "TCGplayer," alone (#250).
                    JoinedText(
                        listOfNotNull(stringResource(priced.source.valueBasisName()), date),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = align,
                        separator = ", ",
                    )
                    coverage?.let {
                        Text(
                            it,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = align,
                        )
                    }
                }
            } else if (detail.copies.isNotEmpty()) {
                // Owned copies but no price in this market: say so, naming it, as the set's row on Collections does (#218).
                Text(
                    stringResource(R.string.collections_not_priced, stringResource(source.marketName())),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = align,
                    modifier = modifier.padding(top = Spacing.xs),
                )
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().padding(top = Spacing.xs)) {
            if (isNarrowRow(maxWidth, LocalDensity.current.fontScale)) {
                Column {
                    counts(Modifier.fillMaxWidth())
                    price(Modifier.fillMaxWidth(), true)
                }
            } else {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Spacing.md)) {
                    counts(Modifier.weight(1.6f))
                    price(Modifier.weight(1f), false)
                }
            }
        }
        // The bar fills with the count it sits under. Milestones count the main set, so their marks show only while the
        // two are the same (no secret rares in the set).
        if (split) {
            CompletionBar(owned, total, Modifier.padding(top = Spacing.md))
        } else {
            CompletionBar(progress.base, progress.printedTotal, Modifier.padding(top = Spacing.md), marks = MilestoneMarks)
        }
    }
}

/**
 * The control row above the grid (#165): All, Owned and Missing, the language chip for sets in two or more
 * languages, and at the end the view toggle and the legend's info button. Everything wraps rather than scrolls, so no
 * chip is ever cut off or hidden past the edge at a large font (council review, #218); on a phone at 1x the filters
 * and buttons fit one line, the language chip may take a second. Missing counts every slot the Missing filter shows,
 * secret rares included, so it adds up with the header's 7/165 and "Secret rares 0/42" lines together (#161, #218).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun FilterRow(
    state: SetDetailUiState,
    detail: SetDetail,
    onFilter: (SlotFilter) -> Unit,
    onLanguages: () -> Unit,
    onMode: (SetViewMode) -> Unit,
    onToggleLegend: () -> Unit,
) {
    val missing = detail.missing
    val compact = state.mode == SetViewMode.COMPACT
    FlowRow(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        // All, Owned and Missing all count slots, so the three add up (200 + 7 = 207, #218).
        ChoiceChip(
            state.filter == SlotFilter.ALL,
            { onFilter(SlotFilter.ALL) },
            stringResource(R.string.collections_filter_all_count, detail.slots.size),
        )
        ChoiceChip(
            state.filter == SlotFilter.OWNED,
            { onFilter(SlotFilter.OWNED) },
            stringResource(R.string.collections_filter_owned, detail.ownedNumbers),
        )
        ChoiceChip(
            state.filter == SlotFilter.MISSING,
            { onFilter(SlotFilter.MISSING) },
            stringResource(R.string.collections_filter_missing, missing.total),
        )
        if (detail.languages.size >= 2) {
            val label = languageChipLabel(detail.languages, state.selectedLanguages)
                ?: stringResource(R.string.collections_all_languages)
            val description = stringResource(R.string.collections_languages_chip_description, label)
            // Tinted while a language is chosen, so a narrowed grid never passes for the whole set.
            MenuChip(
                active = state.selectedLanguages.isNotEmpty(),
                onClick = onLanguages,
                label = label,
                modifier = Modifier.semantics { contentDescription = description },
            )
        }
        // The view toggle and the legend's info button end whichever line they land on: the filters' line when
        // they fit, else the language chip's.
        // Moved out by the icon buttons' inner padding, so the info icon ends on the screen's gutter like the value above.
        Row(
            Modifier.weight(1f).offset(x = IconInset),
            horizontalArrangement = Arrangement.End,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(
                onClick = { onMode(if (compact) SetViewMode.CARDS else SetViewMode.COMPACT) },
                modifier = Modifier.padding(start = Spacing.xs).focusRing(CircleShape),
            ) {
                Icon(
                    painterResource(if (compact) R.drawable.ic_view_cards else R.drawable.ic_view_compact),
                    contentDescription = stringResource(
                        if (compact) R.string.collections_view_show_cards else R.string.collections_view_show_compact,
                    ),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            IconToggleButton(
                checked = state.legendShown,
                onCheckedChange = { onToggleLegend() },
                modifier = Modifier.focusRing(CircleShape),
                // Pearl's selection tint behind the icon while the legend is open, as on a selected chip (ADR 0014).
                colors = IconButtonDefaults.iconToggleButtonColors(
                    checkedContainerColor = MaterialTheme.colorScheme.secondaryContainer,
                ),
            ) {
                Icon(
                    painterResource(R.drawable.ic_info),
                    contentDescription = stringResource(R.string.collections_legend_toggle),
                    tint = if (state.legendShown) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** The set's languages behind the language chip (#165); a choice applies at once, as the chips did in the row. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LanguageSheet(languages: List<String>, selected: Set<String>, onToggle: (String?) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(
        modifier = demoModalModifier(),
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = MaterialTheme.shapes.extraLarge.copy(bottomStart = CornerSize(0.dp), bottomEnd = CornerSize(0.dp)),
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
    ) {
        Column(Modifier.navigationBarsPadding().padding(bottom = Spacing.xl)) {
            Text(
                stringResource(R.string.collections_languages_title),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.padding(horizontal = ScreenPadding).semantics { heading() },
            )
            LanguageChips(languages, selected, onToggle, Modifier.padding(top = Spacing.md))
        }
    }
}

@Composable
private fun slotDescription(slot: SetSlot, printedTotal: Int): String {
    val number = padCollectorNumber(slot.localId, printedTotal)
    val label = listOfNotNull(number, slot.card?.name).joinToString(" ")
    return stringResource(
        if (slot.owned) R.string.collections_slot_owned_description else R.string.collections_slot_missing_description,
        label,
    )
}

/**
 * A numbered checklist slot (ADR 0014): owned is solid sea-glass with a white number, missing is hollow with an
 * outline and a muted number, so shape carries the meaning and not a tint. The selected missing slot (the one in
 * the bar below) gets a thicker ink outline. TalkBack reads "006 Bulbasaur, owned".
 */
@Composable
private fun CompactSlot(slot: SetSlot, printedTotal: Int, selected: Boolean, onClick: () -> Unit) {
    val extra = LumifoilTheme.colors
    val shape = MaterialTheme.shapes.extraSmall
    val border = when {
        selected -> BorderStroke(2.dp, MaterialTheme.colorScheme.onSurface)
        slot.owned -> null
        else -> BorderStroke(1.5.dp, extra.missingSlotOutline)
    }
    val description = slotDescription(slot, printedTotal)
    Box(
        Modifier
            .aspectRatio(1.15f)
            .heightIn(min = Spacing.touchTarget)
            .focusRing(shape)
            .clip(shape)
            .then(if (slot.owned) Modifier.background(extra.ownedSlot) else Modifier)
            .then(if (border != null) Modifier.border(border, shape) else Modifier)
            // A missing slot opens the bar below, and TalkBack says so before the tap (#218).
            .clickable(onClickLabel = if (slot.owned) null else stringResource(R.string.collections_missing_slot_open), onClick = onClick)
            .semantics {
                contentDescription = description
                this.selected = selected
            },
        contentAlignment = Alignment.Center,
    ) {
        val style = numberStyle(MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold))
        Text(
            text = padCollectorNumber(slot.localId, printedTotal),
            style = style,
            color = if (slot.owned) extra.onOwnedSlot else extra.onMissingSlot,
            maxLines = 1,
            overflow = TextOverflow.Clip,
            // Long numbers (TG05, SWSH001) shrink to fit the slot at large font instead of being cut off (#250);
            // "006" keeps its size.
            autoSize = TextAutoSize.StepBased(
                minFontSize = with(LocalDensity.current) { SlotNumberMinSize.toSp() },
                maxFontSize = style.fontSize,
            ),
            modifier = Modifier.padding(horizontal = Spacing.xxs),
        )
    }
}

/** The smallest a long collector number shrinks to in a compact slot, in dp so a large font cannot undo it. */
private val SlotNumberMinSize = 9.dp

/**
 * A slot in the Cards view: owned cards in full colour, missing ones grey and faded with the hollow slot outline and
 * the word "Missing" on a line under the number. Without art (none on the CDN, or offline before the first load)
 * the numbered placeholder shows.
 */
@Composable
private fun CardSlot(slot: SetSlot, printedTotal: Int, photos: OwnPhotos, selected: Boolean, onClick: () -> Unit) {
    val description = slotDescription(slot, printedTotal)
    val shape = MaterialTheme.shapes.small
    val outline = when {
        selected -> BorderStroke(2.dp, MaterialTheme.colorScheme.onSurface)
        slot.owned -> null
        else -> BorderStroke(1.5.dp, LumifoilTheme.colors.missingSlotOutline)
    }
    Column(
        Modifier
            .focusRing(shape)
            // A missing slot opens the bar below, and TalkBack says so before the tap (#218).
            .clickable(onClickLabel = if (slot.owned) null else stringResource(R.string.collections_missing_slot_open), onClick = onClick)
            .semantics {
                contentDescription = description
                this.selected = selected
            },
    ) {
        CardImage(
            card = slot.card,
            localId = slot.localId,
            printedTotal = printedTotal,
            modifier = Modifier.fillMaxWidth().then(if (outline != null) Modifier.border(outline, shape) else Modifier),
            ownPhoto = photos.firstOf(slot.copyUuids),
            preferOwnPhoto = photos.preferOwn,
            missing = !slot.owned,
        )
        Text(
            text = padCollectorNumber(slot.localId, printedTotal),
            style = numberStyle(MaterialTheme.typography.labelSmall),
            color = if (slot.owned) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = Spacing.xs),
        )
        // "Missing" on its own line: next to the number it was cut to "Miss…" at 1.3x font size (#101).
        if (!slot.owned) {
            Text(
                text = stringResource(R.string.collections_slot_missing),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** The bar for a missing slot: its number and name, why it is missing, and Open card when the card is installed. */
@Composable
private fun MissingSlotBar(slot: SetSlot, printedTotal: Int, onOpen: (() -> Unit)?, onClose: () -> Unit) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainer, shadowElevation = 6.dp) {
        Column {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(
                Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(start = ScreenPadding, end = Spacing.xs, top = Spacing.sm, bottom = Spacing.sm),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // Announced when it opens, so a TalkBack user hears which card it is and that "Open card" is here (#218).
                Column(Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite }) {
                    Text(
                        text = buildAnnotatedString {
                            val total = printedTotal.takeIf { it > 0 }
                            append(
                                numberOverTotal(
                                    padCollectorNumber(slot.localId, total),
                                    total?.let { padCollectorNumber(it.toString(), it) },
                                    MaterialTheme.colorScheme.onSurfaceVariant,
                                ),
                            )
                            slot.card?.name?.let { append("  "); append(it) }
                        },
                        style = numberStyle(MaterialTheme.typography.titleSmall),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = if (slot.otherLanguagesOnly) {
                            stringResource(R.string.collections_slot_other_languages)
                        } else if (slot.card == null) {
                            stringResource(R.string.collections_slot_unknown)
                        } else {
                            stringResource(R.string.collections_slot_missing)
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (onOpen != null) {
                    TextAction(stringResource(R.string.collections_open_card), onClick = onOpen)
                }
                IconButton(onClick = onClose, modifier = Modifier.focusRing(CircleShape)) {
                    Icon(painterResource(R.drawable.ic_close), stringResource(R.string.collections_slot_close))
                }
            }
        }
    }
}

/** Scale a newly filled slot starts from before it springs to full size (#169). */
private const val PulseFrom = 0.7f

/** [content] springs from small to full size once when [pulse] is true on its first composition; else it just shows. */
@Composable
private fun PulseOnce(pulse: Boolean, content: @Composable () -> Unit) {
    val scale = remember { Animatable(if (pulse) PulseFrom else 1f) }
    LaunchedEffect(Unit) {
        if (scale.value != 1f) scale.animateTo(1f, spring(dampingRatio = 0.45f, stiffness = Spring.StiffnessLow))
    }
    Box(Modifier.graphicsLayer { scaleX = scale.value; scaleY = scale.value }) { content() }
}

/**
 * A milestone of this set (#169) reached since it was last celebrated: "50 % of 151 (EN)", or "151 (EN) complete"
 * with Share certificate. Shown once; OK puts it away.
 */
@Composable
private fun MilestoneBanner(milestone: Milestone, onShare: () -> Unit, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val label = "${milestone.set.name} (${milestone.language.uppercase()})"
    Column(
        Modifier
            .fillMaxWidth()
            .padding(top = Spacing.sm)
            .clip(MaterialTheme.shapes.medium)
            .background(colors.secondaryContainer)
            .padding(horizontal = Spacing.md, vertical = Spacing.sm)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        verticalArrangement = Arrangement.spacedBy(Spacing.xs),
    ) {
        Text(
            if (milestone.complete) {
                stringResource(R.string.milestone_complete, label)
            } else {
                stringResource(R.string.milestone_reached, milestone.level, label)
            },
            style = MaterialTheme.typography.titleSmall,
            color = colors.onSurface,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(Spacing.md)) {
            if (milestone.complete) TextAction(stringResource(R.string.milestone_share_certificate), onClick = onShare)
            TextAction(stringResource(R.string.milestone_dismiss), onClick = onDismiss)
        }
    }
}

/** The 25, 50 and 75 % milestones (#169) as marks on the completion bar; 100 % is its end. */
private val MilestoneMarks = Milestones.LEVELS.filter { it < 100 }.map { it / 100f }

/** A number past the printed total, or a lettered one (TG05): a secret rare, as the header counts them. */
private fun isSecretNumber(localId: String, printedTotal: Int): Boolean =
    printedTotal > 0 && numberKey(localId).toIntOrNull()?.let { it in 1..printedTotal } != true

