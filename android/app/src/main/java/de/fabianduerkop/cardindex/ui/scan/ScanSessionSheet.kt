// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.scan

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.recognition.RefCard
import de.fabianduerkop.cardindex.ui.components.CollectorNumber
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.collections.formatDate
import java.time.ZoneId
import de.fabianduerkop.cardindex.ui.review.conditionLabel
import de.fabianduerkop.cardindex.ui.review.editionLabel
import de.fabianduerkop.cardindex.ui.review.finishLabel
import de.fabianduerkop.cardindex.ui.theme.Spacing

/**
 * The expanded scan session, inside the Scan screen's bottom sheet: title, the caller's [header] (goal, milestone,
 * count and value), the receipt once something was added, and every decision still in [ScanTray.history], newest
 * first. Added copies open their card and offer Change; queued cards open Review and say why they wait there.
 */
@Composable
internal fun ScanSessionSheet(
    tray: ScanTray,
    priceSource: PriceSource,
    onOpenCard: (String, String) -> Unit,
    /** Opens Review on exactly the tapped scan (#275). */
    onReviewItem: (Long) -> Unit,
    /** Ids still waiting in Review; null while unknown, when every queued row counts as waiting (#275). */
    pendingReview: Set<Long>?,
    onChange: (LastScan.Added) -> Unit,
    onReceipt: () -> Unit,
    header: @Composable () -> Unit,
) {
    val bars = WindowInsets.navigationBars.asPaddingValues()
    val direction = LocalLayoutDirection.current
    val newestFirst = tray.history.asReversed()
    LazyColumn(
        Modifier.fillMaxWidth(),
        contentPadding = PaddingValues(
            start = Spacing.gutter + bars.calculateStartPadding(direction),
            end = Spacing.gutter + bars.calculateEndPadding(direction),
            bottom = Spacing.xl + bars.calculateBottomPadding(),
        ),
        verticalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        item(key = "title", contentType = "title") {
            Text(
                stringResource(R.string.scan_session_sheet_title),
                Modifier.semantics { heading() },
                style = MaterialTheme.typography.headlineSmall,
            )
        }
        item(key = "header", contentType = "header") { header() }
        if (tray.added > 0) {
            item(key = "receipt", contentType = "receipt") {
                TextAction(stringResource(R.string.scan_receipt_open), onClick = onReceipt, alignToText = true)
            }
        }
        if (newestFirst.isEmpty()) {
            item(key = "empty", contentType = "empty") {
                Text(
                    stringResource(if (tray.scanned == 0) R.string.scan_session_sheet_empty else R.string.scan_tray_nothing_left),
                    Modifier
                        .fillMaxWidth()
                        .background(MaterialTheme.colorScheme.surfaceContainer, MaterialTheme.shapes.large)
                        .padding(Spacing.lg),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        items(
            newestFirst,
            key = { scan ->
                when (scan) {
                    is LastScan.Added -> "added-${scan.copyId}"
                    is LastScan.Queued -> "queued-${scan.itemId}"
                }
            },
            contentType = { it::class },
        ) { scan ->
            when (scan) {
                is LastScan.Added -> AddedRow(scan, priceSource, onOpenCard, onChange)
                is LastScan.Queued -> QueuedRow(scan, resolved = pendingReview != null && scan.itemId !in pendingReview) { onReviewItem(scan.itemId) }
            }
        }
        // Older decisions left the history (past MAX_UNDO); they stay saved, only this list stops showing them.
        if (tray.scanned > newestFirst.size && newestFirst.isNotEmpty()) {
            item(key = "limit", contentType = "limit") {
                Text(
                    stringResource(R.string.scan_session_sheet_limit, newestFirst.size),
                    Modifier.padding(top = Spacing.xs),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}

/** An added copy: tap opens its card, Change edits finish, edition and condition. */
@Composable
private fun AddedRow(
    scan: LastScan.Added,
    priceSource: PriceSource,
    onOpenCard: (String, String) -> Unit,
    onChange: (LastScan.Added) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.large
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.surfaceContainer),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .focusRing(shape)
                .clickable(role = Role.Button, onClickLabel = stringResource(R.string.collections_open_card)) {
                    onOpenCard(scan.card.cardId, scan.card.lang)
                }
                .heightIn(min = 72.dp)
                .padding(start = Spacing.md, end = Spacing.md, top = Spacing.md),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.md),
        ) {
            ScanThumbnail(scan.card)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
                CardLines(scan.card)
                Text(
                    stringResource(R.string.scan_added, scan.card.setName, languageName(scan.card.lang)),
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                )
                val v = scan.variant
                Text(
                    stringResource(
                        if (v.chosen) R.string.scan_variant_chosen else R.string.scan_variant_default,
                        stringResource(finishLabel(v.finish)),
                        stringResource(editionLabel(v.edition)),
                        stringResource(conditionLabel(v.condition)),
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurface,
                )
                scan.ownQuote(priceSource)?.let { quote ->
                    val line = stringResource(sessionPriceLine(quote.source), Money.format(quote.amountMinor, quote.currency))
                    val date = quote.priceDate?.let { formatDate(it.atZone(ZoneId.systemDefault()).toLocalDate()) }
                    Text(
                        if (date != null) stringResource(R.string.scan_price_dated, line, date) else line,
                        style = MaterialTheme.typography.titleSmall,
                    )
                }
            }
            Icon(painterResource(R.drawable.ic_chevron_right), null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
        }
        TextAction(
            stringResource(R.string.scan_variant_change),
            onClick = { onChange(scan) },
            modifier = Modifier.align(Alignment.End).padding(end = Spacing.xs),
            contentDescription = stringResource(R.string.scan_variant_change_description, cardTitle(scan.card)),
        )
    }
}

/**
 * A card queued for Review, with its reason; tap opens Review on this scan (#275). Once resolved there the row says
 * so, and Review reports it rather than opening another scan.
 */
@Composable
private fun QueuedRow(scan: LastScan.Queued, resolved: Boolean, onReview: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.large
    Row(
        Modifier
            .fillMaxWidth()
            .focusRing(shape)
            .clip(shape)
            .background(colors.surfaceContainer)
            .clickable(
                role = Role.Button,
                onClickLabel = stringResource(if (resolved) R.string.scan_queued_resolved else R.string.scan_review),
                onClick = onReview,
            )
            .heightIn(min = 72.dp)
            .padding(Spacing.md),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.md),
    ) {
        ScanThumbnail(scan.card)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
            CardLines(scan.card)
            Text(
                if (resolved) {
                    stringResource(R.string.scan_queued_resolved_caption)
                } else {
                    stringResource(R.string.scan_queued, stringResource(reasonText(scan.reason)))
                },
                style = MaterialTheme.typography.bodyMedium,
                color = if (resolved) colors.onSurfaceVariant else colors.tertiary,
            )
            Text(
                languageName(scan.card.lang),
                style = MaterialTheme.typography.bodyMedium,
                color = colors.onSurfaceVariant,
            )
        }
        Icon(painterResource(R.drawable.ic_chevron_right), null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
    }
}

/** Collector number, then the name: as the tray's latest scan shows them. */
@Composable
private fun CardLines(card: RefCard) {
    CollectorNumber(localId = card.localId, printedTotal = card.official, style = MaterialTheme.typography.titleMedium)
    Text(card.name, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
}

private fun sessionPriceLine(source: PriceSource): Int = when (source) {
    PriceSource.CARDMARKET -> R.string.scan_price_cardmarket
    PriceSource.TCGPLAYER -> R.string.scan_price_tcgplayer
}
