// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import android.widget.Toast
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.db.CachedPriceEntity
import de.fabianduerkop.cardindex.data.prices.HistoryRange
import de.fabianduerkop.cardindex.data.prices.MarketLinks
import de.fabianduerkop.cardindex.data.prices.PriceFreshness
import de.fabianduerkop.cardindex.data.prices.PricePoint
import de.fabianduerkop.cardindex.data.prices.PriceQuote
import de.fabianduerkop.cardindex.data.prices.PriceSelection
import de.fabianduerkop.cardindex.data.prices.RefreshResult
import de.fabianduerkop.cardindex.data.prices.WeeklyPriceChange
import de.fabianduerkop.cardindex.data.prices.WeeklyTrend
import de.fabianduerkop.cardindex.data.prices.currency
import de.fabianduerkop.cardindex.data.prices.forLanguage
import de.fabianduerkop.cardindex.data.prices.weekPoints
import de.fabianduerkop.cardindex.model.Edition
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.PriceVariant
import de.fabianduerkop.cardindex.ui.components.DataRow
import de.fabianduerkop.cardindex.ui.components.JoinedText
import de.fabianduerkop.cardindex.ui.components.NoticeTone
import de.fabianduerkop.cardindex.ui.components.StatusNotice
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.TextActionInset
import de.fabianduerkop.cardindex.ui.components.demoModalModifier
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.Spacing
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

@StringRes
internal fun PriceSource.label(): Int =
    if (this == PriceSource.CARDMARKET) R.string.price_label_cardmarket else R.string.price_label_tcgplayer

/** The market's bare name, "Cardmarket" or "TCGplayer". */
@StringRes
internal fun PriceSource.marketName(): Int =
    if (this == PriceSource.CARDMARKET) R.string.settings_price_cardmarket_name else R.string.settings_price_tcgplayer_name

/**
 * The market as the basis of a summed value: "Cardmarket trend, all languages" (its trend pools the languages, so a
 * language-filtered set must not read as language-specific prices, #250), else the market's name.
 */
@StringRes
internal fun PriceSource.valueBasisName(): Int =
    if (this == PriceSource.CARDMARKET) R.string.price_cardmarket_value_basis else marketName()

/** Just the market's name, for a choice between the two. */
@StringRes
internal fun PriceSource.shortLabel(): Int =
    if (this == PriceSource.CARDMARKET) R.string.settings_price_cardmarket else R.string.settings_price_tcgplayer

@StringRes
internal fun PriceVariant.label(): Int = when (this) {
    PriceVariant.NORMAL -> R.string.finish_normal
    PriceVariant.HOLO -> R.string.finish_holo
    PriceVariant.REVERSE_HOLO -> R.string.finish_reverse_holo
    PriceVariant.FIRST_EDITION -> R.string.edition_first
    PriceVariant.FIRST_EDITION_HOLO -> R.string.edition_first_holo
}

/**
 * "TCGplayer market · Holo": a market's label with the printing its price is for. Cardmarket's plain trend is the
 * card's price across its printings, not a "Normal" one, so it says "All printings" (#221); its reverse holo trend
 * names its printing (#218).
 */
@Composable
internal fun quoteLabel(quote: PriceQuote): List<String> {
    val market = stringResource(quote.source.label())
    val plainTrend = quote.source == PriceSource.CARDMARKET && quote.variant == PriceVariant.NORMAL
    // The plain trend says so, now that the note under the prices no longer claims one printing for both (#221).
    val printing = if (plainTrend) stringResource(R.string.price_all_printings) else stringResource(quote.variant.label())
    // Shown with [JoinedText]: on one line while it fits, the printing on its own line when not (#250).
    return listOf(market, printing)
}

private fun Instant.toLocalDate() = atZone(ZoneId.systemDefault()).toLocalDate()

/**
 * Price of a copy at the end of a list row, with a second line under it (the card language). With [totalCurrency], a
 * price in another currency says that it is not in the list's total: TCGplayer has no price for a German copy, so a
 * dollar total leaves out its euro price instead of converting it. [stacked] lays it out start-aligned for a row that
 * puts it under the details. [change] adds the weekly change of that price under it: amounts with Pro (#173), the
 * weekly percentage without (#186).
 */
@Composable
internal fun QuoteColumn(
    quote: PriceQuote?,
    secondLine: String,
    totalCurrency: String? = null,
    stacked: Boolean = false,
    change: WeeklyTrend? = null,
) {
    val outside = quote != null && totalCurrency != null && quote.currency != totalCurrency
    val price = quote?.let { Money.format(it.amountMinor, it.currency) } ?: "–"
    val priceColor = if (outside) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface
    val notInTotal = if (outside) stringResource(R.string.collections_quote_not_in_total, totalCurrency) else null
    if (stacked) {
        // Under the row's details (#121): the price, then the notes on one line.
        Column {
            Text(price, style = MaterialTheme.typography.titleSmall, color = priceColor)
            change?.let { WeeklyChangeLine(it) }
            JoinedText(
                listOfNotNull(secondLine, notInTotal),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        return
    }
    Column(horizontalAlignment = Alignment.End, modifier = Modifier.padding(start = Spacing.sm).widthIn(max = 128.dp)) {
        Text(price, style = MaterialTheme.typography.titleSmall, color = priceColor)
        // The short form fits the narrow column on one line; the stacked layout above has room for the full one.
        change?.let { WeeklyChangeLine(it, textAlign = TextAlign.End, short = true) }
        Text(
            secondLine,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.End,
        )
        if (notInTotal != null) {
            Text(
                notInTotal,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.End,
            )
        }
    }
}

/** The card detail's own price refresh (#133): running, done (with or without a price), or failed. */
enum class PriceLoad { LOADING, DONE, FAILED }

internal fun RefreshResult.toLoad(): PriceLoad = when (this) {
    is RefreshResult.Updated -> PriceLoad.DONE
    is RefreshResult.Failed -> PriceLoad.FAILED
}

/** What the price box says when it has no price to show (#133). */
internal enum class NoPrice {
    /** Nothing cached yet and the refresh still runs. */
    LOADING,

    /** Nothing cached and the refresh failed: an error with Try again, not "no price". */
    FAILED,

    /** The markets have no price for this card or printing. */
    NONE,
}

internal fun noPrice(prices: List<CachedPriceEntity>, load: PriceLoad): NoPrice = when {
    prices.isNotEmpty() -> NoPrice.NONE
    load == PriceLoad.LOADING -> NoPrice.LOADING
    load == PriceLoad.FAILED -> NoPrice.FAILED
    else -> NoPrice.NONE
}

/** Free history is confined to the exact quote on screen. Never consult a previously unlocked Pro series. */
internal fun cardWeek(prices: List<CachedPriceEntity>, quote: PriceQuote, today: LocalDate): List<PricePoint> =
    prices.firstOrNull { it.source == quote.source && it.variant == quote.variant && it.currency == quote.currency }
        ?.weekPoints(today).orEmpty()

/** Free and Pro use the same seven days. Only when no current quote exists can history choose the printing. */
internal fun publicWeek(
    prices: List<CachedPriceEntity>,
    quote: PriceQuote?,
    primary: PriceSource,
    finish: Finish,
    edition: Edition,
    today: LocalDate,
    load: PriceLoad,
): HistoryUiState {
    val market = quote?.source ?: primary
    val points = if (quote != null) {
        cardWeek(prices, quote, today)
    } else {
        PriceVariant.candidates(market, finish, edition).firstNotNullOfOrNull { variant ->
            prices.firstOrNull { it.source == market && it.currency == market.currency && it.variant == variant }
                ?.weekPoints(today)?.takeIf { it.isNotEmpty() }
        }.orEmpty()
    }
    val status = when (load) {
        PriceLoad.LOADING -> HistoryStatus.LOADING
        PriceLoad.FAILED -> HistoryStatus.FAILED
        PriceLoad.DONE -> HistoryStatus.READY
    }
    return HistoryUiState(HistoryRange.WEEK, points, market.currency, status, market)
}

/**
 * The Sunprint price panel of the card detail screen (design/mockups/sunprint): the market as a concise source button
 * on the left with what its price covers on the right, the big price with its change pill, and with Pro the soft area
 * plot of [history] right under it with the 7D–1Y range control below. The source button opens a sheet with both
 * markets' prices and what each covers; picking one calls [onMarket], which changes this card's price and chart only.
 * Everything explanatory waits below the plot in "Price details and offers": the other market's price, each market's
 * price date, the notes (condition, currencies never converted, an old price) and the offer links. An old main price
 * is called out right under the big price (judged on that market's date, #133).
 *
 * Free users can inspect seven calendar days of the shown price (#270). Pro adds the range selector.
 * The chart is drawn only when [history] is of the big price's market and currency. Without any price the panel says
 * why: still loading, the refresh failed (with [onRetry]), or no market prices it. It never shows a zero.
 */
@Composable
internal fun PriceBox(
    prices: List<CachedPriceEntity>,
    primary: PriceSource,
    finish: Finish,
    edition: Edition,
    cardLanguage: String,
    onMarket: (PriceSource) -> Unit,
    modifier: Modifier = Modifier,
    load: PriceLoad = PriceLoad.DONE,
    onRetry: () -> Unit = {},
    now: Instant = Instant.now(),
    history: HistoryUiState? = null,
    onRange: (HistoryRange) -> Unit = {},
) {
    val (main, secondary) = PriceSelection.pair(prices, primary, finish, edition, cardLanguage)
    val first = main ?: secondary
    val today = now.atZone(ZoneOffset.UTC).toLocalDate()
    if (first == null) {
        Column(modifier.fillMaxWidth()) {
            NoPriceNotice(noPrice(prices, load), onRetry)
            val market = history?.source ?: primary.forLanguage(cardLanguage)
            val chart = history ?: publicWeek(prices, null, market, finish, edition, today, load)
                .takeIf { it.points.size >= 2 }
            if (chart != null) {
                Text(
                    stringResource(market.label()) + " · " + chart.currency,
                    style = MaterialTheme.typography.titleSmall,
                    modifier = Modifier.padding(vertical = Spacing.sm),
                )
                PriceHistoryBlock(chart, if (history != null) onRange else null)
            }
            OfferLinks(prices, primary, cardLanguage, Modifier.padding(top = Spacing.xs))
        }
        return
    }
    Column(modifier.fillMaxWidth()) {
        val second = secondary.takeIf { main != null }
        var choosing by rememberSaveable { mutableStateOf(false) }
        // Only a chart of the big price's market and currency goes under it.
        val chart = history?.takeIf { (it.source == null || it.source == first.source) && it.currency == first.currency }
        val points = remember(history, prices, first, today) {
            val series = if (history == null) cardWeek(prices, first, today) else chart?.points
            series?.takeIf { it.size >= 2 }
        }
        // Seven plotted dates span only six intervals. Use the same week-ago quote as the lists when available.
        val weekly = if (history == null || history.range == HistoryRange.WEEK) {
            WeeklyPriceChange.publicQuote(prices, first, today)
        } else null
        var scrub by remember(points, chart?.range, first.source) { mutableStateOf<Int?>(null) }
        val picked = scrub?.let { points?.getOrNull(it) }

        SourceRow(first, onOpen = { choosing = true })
        Row(
            Modifier.fillMaxWidth().padding(top = Spacing.xxs).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
        ) {
            Text(
                Money.format(picked?.amountMinor ?: first.amountMinor, first.currency),
                style = MaterialTheme.typography.displayMedium,
                modifier = Modifier.weight(1f),
            )
            if (picked != null) {
                val date = formatDate(picked.date)
                TextAction(
                    "$date ×",
                    onClick = { scrub = null },
                    contentDescription = stringResource(R.string.history_clear_selection, date),
                )
            } else {
                Column(horizontalAlignment = Alignment.End) {
                    when {
                        weekly != null -> {
                            TrendBadge(weeklyChangeShortText(weekly), weekly.direction, weeklyChangeDescription(weekly))
                            if (history != null) HistoryAmount(weekly.startMinor, weekly.endMinor, first.currency)
                        }
                        points != null -> {
                            RangeBadge(points, first.currency)
                            if (history != null) HistoryAmount(points.first().amountMinor, points.last().amountMinor, first.currency)
                        }
                    }
                }
            }
        }
        val firstDate = PriceFreshness.of(first, now)
        if (firstDate.stale) {
            StatusNotice(
                stringResource(R.string.price_stale, stringResource(first.source.marketName()), formatDate(firstDate.date.toLocalDate())),
                tone = NoticeTone.WARNING,
                announce = false,
                modifier = Modifier.padding(top = Spacing.sm),
            )
        }
        if (points != null) {
            HistoryPlot(points, first.currency, scrub, { scrub = it }, Modifier.padding(top = Spacing.sm))
            if (chart?.status == HistoryStatus.FAILED || (history == null && load == PriceLoad.FAILED)) {
                Text(
                    stringResource(R.string.history_offline),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = Spacing.xs),
                )
            }
        } else if (history != null) {
            PlotPlaceholder(stringResource((chart?.status ?: HistoryStatus.LOADING).note()))
        }
        if (history != null) {
            RangeSelector(history.range, { scrub = null; onRange(it) }, Modifier.padding(top = Spacing.xs))
        }
        PriceDetails(first, second, prices, cardLanguage, now)
        if (choosing) {
            SourceSheet(first, second, now, onPick = onMarket, onDismiss = { choosing = false })
        }
    }
}

/** What the panel says without a price (#133). */
@Composable
private fun NoPriceNotice(state: NoPrice, onRetry: () -> Unit) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    when (state) {
        NoPrice.LOADING -> Text(stringResource(R.string.price_loading), style = MaterialTheme.typography.bodyMedium, color = muted)
        NoPrice.FAILED -> StatusNotice(
            stringResource(R.string.price_failed),
            tone = NoticeTone.ERROR,
            actionLabel = stringResource(R.string.price_retry),
            onAction = onRetry,
        )
        NoPrice.NONE -> {
            Text(stringResource(R.string.price_none), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(R.string.price_none_hint),
                style = MaterialTheme.typography.bodySmall,
                color = muted,
                modifier = Modifier.padding(top = Spacing.xs),
            )
        }
    }
}

/** "Cardmarket trend" or "TCGplayer market": the source button's concise label. */
@StringRes
private fun PriceSource.sourceButtonLabel(): Int =
    if (this == PriceSource.CARDMARKET) R.string.library_cardmarket else R.string.price_label_tcgplayer

/**
 * What a price covers, for the right of the source row: "All languages" for Cardmarket's trend (plus its printing when
 * it is not the plain trend, #218), the printing for TCGplayer. The full label with "All printings" (#221) is in the
 * button's spoken label and the sheet.
 */
@Composable
private fun basisParts(quote: PriceQuote): List<String> = buildList {
    if (quote.source == PriceSource.CARDMARKET) {
        add(stringResource(R.string.library_all_languages))
        if (quote.variant != PriceVariant.NORMAL) add(stringResource(quote.variant.label()))
    } else {
        add(stringResource(quote.variant.label()))
    }
}

/** The mockup's quote row: the source button with its chevron on the left, the basis on the right. */
@Composable
private fun SourceRow(quote: PriceQuote, onOpen: () -> Unit) {
    val spoken = quoteLabel(quote).joinToString(", ")
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier
                .focusRing(MaterialTheme.shapes.small)
                .clip(MaterialTheme.shapes.small)
                .clickable(role = Role.Button, onClickLabel = stringResource(R.string.library_price_source), onClick = onOpen)
                .heightIn(min = Spacing.touchTarget)
                .semantics { contentDescription = spoken },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
        ) {
            Text(
                stringResource(quote.source.sourceButtonLabel()),
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.clearAndSetSemantics {},
            )
            Icon(painterResource(R.drawable.ic_expand_more), contentDescription = null, modifier = Modifier.size(18.dp))
        }
        Spacer(Modifier.weight(1f).widthIn(min = Spacing.sm))
        // Part of the button's spoken label already.
        JoinedText(
            basisParts(quote),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.End,
            modifier = Modifier.clearAndSetSemantics {},
        )
    }
}

/**
 * One date per market shown (#133): with two on different days, each names its market on its own line, the date
 * unbreakable (#221); on the same day, one.
 */
@Composable
private fun pricesDateText(quotes: List<PriceQuote>, now: Instant): String {
    val dates = quotes.map { PriceFreshness.of(it, now) }
    return if (dates.map { it.date.toLocalDate() }.distinct().size == 1) {
        stringResource(R.string.price_as_of, formatDate(dates.first().date.toLocalDate()))
    } else {
        dates.map {
            val date = formatDate(it.date.toLocalDate()).replace(' ', ' ')
            stringResource(R.string.price_market_as_of, stringResource(it.source.marketName()), date)
        }.joinToString("\n")
    }
}

/**
 * "Price details and offers", below the plot and closed at first: the other market's price, the price dates, the notes
 * and the offer links. The heading shows the other market's price, so it is worth opening without reading notes.
 */
@Composable
private fun PriceDetails(
    first: PriceQuote,
    second: PriceQuote?,
    prices: List<CachedPriceEntity>,
    cardLanguage: String,
    now: Instant,
) {
    var open by rememberSaveable { mutableStateOf(false) }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    HorizontalDivider(Modifier.padding(top = Spacing.md), color = MaterialTheme.colorScheme.outlineVariant)
    Row(
        Modifier
            .fillMaxWidth()
            .focusRing(MaterialTheme.shapes.small)
            .clickable(role = Role.Button) { open = !open }
            .heightIn(min = Spacing.touchTarget)
            .semantics {
                if (open) collapse { open = false; true } else expand { open = true; true }
            },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        Text(
            stringResource(R.string.library_more),
            style = MaterialTheme.typography.titleSmall,
            modifier = Modifier.weight(1f),
        )
        if (!open && second != null) {
            Text(
                stringResource(second.source.marketName()) + " " + Money.format(second.amountMinor, second.currency),
                style = MaterialTheme.typography.bodySmall,
                color = muted,
            )
        }
        Icon(
            painterResource(R.drawable.ic_expand_more),
            contentDescription = null,
            modifier = Modifier.size(20.dp).rotate(if (open) 180f else 0f),
        )
    }
    if (!open) return
    Column(Modifier.fillMaxWidth().padding(bottom = Spacing.sm)) {
        second?.let { DataRow(quoteLabel(it), Money.format(it.amountMinor, it.currency)) }
        val quotes = listOfNotNull(first, second)
        val notes = buildList {
            add(pricesDateText(quotes, now))
            add(stringResource(R.string.price_not_condition))
            if (second != null && second.currency != first.currency) add(stringResource(R.string.price_currencies))
            // The main price's age is called out under it; the other market's here.
            second?.let { PriceFreshness.of(it, now) }?.takeIf { it.stale }?.let {
                add(stringResource(R.string.price_stale, stringResource(it.source.marketName()), formatDate(it.date.toLocalDate())))
            }
        }
        notes.forEach {
            Text(it, style = MaterialTheme.typography.bodySmall, color = muted, modifier = Modifier.padding(top = Spacing.sm))
        }
        OfferLinks(prices, first.source, cardLanguage, Modifier.padding(top = Spacing.xs))
    }
}

/**
 * Links to the markets' offers, the leading market's first (#218). Cardmarket's filters the offers by the card's
 * language because the free price mixes languages. With no app for web links, openUri throws instead of opening
 * nothing; it says so instead of crashing (#218).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun OfferLinks(prices: List<CachedPriceEntity>, leading: PriceSource, cardLanguage: String, modifier: Modifier = Modifier) {
    val cardmarketId = prices.firstNotNullOfOrNull { it.productId.takeIf { _ -> it.source == PriceSource.CARDMARKET } }
    val tcgplayerId = prices.firstNotNullOfOrNull { it.productId.takeIf { _ -> it.source == PriceSource.TCGPLAYER } }
    if (cardmarketId == null && tcgplayerId == null) return
    val uriHandler = LocalUriHandler.current
    val context = LocalContext.current
    val noBrowser = stringResource(R.string.price_no_browser)
    val open: (String) -> Unit = { url ->
        if (runCatching { uriHandler.openUri(url) }.isFailure) Toast.makeText(context, noBrowser, Toast.LENGTH_LONG).show()
    }
    val cardmarketLink: @Composable () -> Unit = {
        if (cardmarketId != null) {
            TextAction(
                if (MarketLinks.filtersLanguage(cardLanguage)) {
                    stringResource(R.string.price_open_cardmarket_language, languageName(cardLanguage))
                } else {
                    stringResource(R.string.price_open_cardmarket)
                },
                onClick = { open(MarketLinks.cardmarket(cardmarketId, cardLanguage)) },
                external = true,
            )
        }
    }
    val tcgplayerLink: @Composable () -> Unit = {
        if (tcgplayerId != null) {
            TextAction(
                stringResource(R.string.price_open_tcgplayer),
                onClick = { open(MarketLinks.tcgplayer(tcgplayerId)) },
                external = true,
            )
        }
    }
    // Moved back by the buttons' inner padding, so the first link starts on the text column above.
    FlowRow(modifier.offset(x = -TextActionInset)) {
        if (leading == PriceSource.TCGPLAYER) {
            tcgplayerLink()
            cardmarketLink()
        } else {
            cardmarketLink()
            tcgplayerLink()
        }
    }
}

/**
 * The mockup's "Price source" sheet: each priced market with its amount and what it covers, the shown one checked,
 * then the scope of the choice (this card only, never the collection market) and the notes. Picking the other market
 * calls [onPick]; the panel's price and chart follow it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SourceSheet(
    first: PriceQuote,
    second: PriceQuote?,
    now: Instant,
    onPick: (PriceSource) -> Unit,
    onDismiss: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val quotes = listOfNotNull(first, second)
    ModalBottomSheet(
        modifier = demoModalModifier(),
        onDismissRequest = onDismiss,
        sheetState = sheetState,
    ) {
        Column(
            Modifier.fillMaxWidth().navigationBarsPadding().verticalScroll(rememberScrollState())
                .padding(horizontal = Spacing.lg).padding(bottom = Spacing.lg),
        ) {
            Text(
                stringResource(R.string.library_price_source),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.semantics { heading() },
            )
            Text(
                pricesDateText(quotes, now),
                style = MaterialTheme.typography.bodySmall,
                color = muted,
                modifier = Modifier.padding(top = Spacing.xs, bottom = Spacing.sm),
            )
            Column(Modifier.selectableGroup()) {
                quotes.forEach { quote ->
                    val chosen = quote == first
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .focusRing(MaterialTheme.shapes.small)
                            .clip(MaterialTheme.shapes.small)
                            .selectable(selected = chosen, role = Role.RadioButton) {
                                if (!chosen) onPick(quote.source)
                                scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() }
                            }
                            .heightIn(min = 64.dp)
                            .padding(vertical = Spacing.sm),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(Spacing.md),
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                stringResource(quote.source.marketName()) + " · " + Money.format(quote.amountMinor, quote.currency),
                                style = MaterialTheme.typography.titleSmall,
                            )
                            JoinedText(quoteLabel(quote), style = MaterialTheme.typography.bodySmall, color = muted)
                        }
                        if (chosen) Icon(painterResource(R.drawable.ic_check), contentDescription = null)
                    }
                }
            }
            val notes = buildList {
                add(stringResource(R.string.library_price_note))
                add(stringResource(R.string.price_not_condition))
                if (second != null && second.currency != first.currency) add(stringResource(R.string.price_currencies))
            }
            notes.forEach {
                Text(it, style = MaterialTheme.typography.bodySmall, color = muted, modifier = Modifier.padding(top = Spacing.sm))
            }
        }
    }
}
