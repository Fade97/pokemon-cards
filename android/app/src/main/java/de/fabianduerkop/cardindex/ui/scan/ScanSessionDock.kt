// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.scan

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.recognition.RefCard
import de.fabianduerkop.cardindex.ui.components.CARD_ASPECT
import de.fabianduerkop.cardindex.ui.components.CardPlaceholder
import de.fabianduerkop.cardindex.ui.components.CollectorNumber
import de.fabianduerkop.cardindex.ui.components.CountBadge
import de.fabianduerkop.cardindex.ui.components.LumifoilMark
import de.fabianduerkop.cardindex.ui.components.PartSeparator
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.review.conditionLabel
import de.fabianduerkop.cardindex.ui.review.editionLabel
import de.fabianduerkop.cardindex.ui.review.finishLabel
import de.fabianduerkop.cardindex.ui.theme.Spacing
import de.fabianduerkop.cardindex.ui.theme.TabularFigures

/**
 * The bottom of the Scan screen while scanning (#271): one paper surface with two flat rows, so rapid scanning always
 * shows where the session stands. First the session (how many added, what they are worth, the way into the session
 * sheet and the review queue), then the most recent decision with Undo a thumb away. Everything else about the session
 * (market and date, first goal, milestones, full history, receipt) lives in the session sheet [onSession] opens.
 *
 * The parent caps the height (`heightIn(max = …)`); the content only scrolls when large text needs more than that.
 * The latest row keeps one minimum height whether it is empty, a hit, a queued card or a notice, so the camera above
 * doesn't jump between scans.
 */
@Composable
internal fun ScanSessionDock(
    tray: ScanTray,
    toReview: Int,
    priceSource: PriceSource,
    introSeen: Boolean,
    /** Ids still waiting in Review; null while unknown (#275). */
    pendingReview: Set<Long>?,
    onSession: () -> Unit,
    onReview: () -> Unit,
    /** The latest queued scan opens Review on exactly that scan (#275); [onReview] keeps the oldest-first queue. */
    onReviewItem: (Long) -> Unit,
    onOpenCard: (String, String) -> Unit,
    onChange: (LastScan.Added) -> Unit,
    onUndo: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val shape = MaterialTheme.shapes.extraLarge.copy(bottomStart = CornerSize(0.dp), bottomEnd = CornerSize(0.dp))
    // A hairline on the rounded top only: on the dark camera ground the paper's edge vanished in dark mode (#221).
    val edge = MaterialTheme.colorScheme.outlineVariant
    Surface(
        modifier.drawWithContent {
            drawContent()
            val outline = shape.createOutline(size, layoutDirection, this)
            clipRect(bottom = DockEdgeHeight.toPx()) { drawOutline(outline, edge, style = Stroke(1.dp.toPx())) }
        },
        color = MaterialTheme.colorScheme.surface,
        shape = shape,
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .navigationBarsPadding()
                .padding(start = Spacing.gutter, end = Spacing.gutter, top = Spacing.sm, bottom = Spacing.xs),
        ) {
            SessionRow(tray, toReview, priceSource, onSession, onReview)
            HorizontalDivider(thickness = 1.dp, color = MaterialTheme.colorScheme.outlineVariant)
            LatestRow(tray, priceSource, introSeen, pendingReview, onReviewItem, onOpenCard, onChange, onUndo)
        }
    }
}

/**
 * "12 added · €48.20" with an up chevron: the whole left part opens the session sheet, also before anything was
 * added. The Review button beside it always shows the global queue's count, zero included.
 */
@Composable
private fun SessionRow(
    tray: ScanTray,
    toReview: Int,
    priceSource: PriceSource,
    onSession: () -> Unit,
    onReview: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val value = sessionLine(tray, priceSource)
    val spoken = listOf(pluralStringResource(R.plurals.scan_session_added, tray.added, tray.added), value.text).joinToString(PartSeparator)
    val openLabel = stringResource(R.string.scan_dock_open_session)
    val rowShape = MaterialTheme.shapes.medium
    Row(
        Modifier.fillMaxWidth().heightIn(min = SessionRowHeight),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        Row(
            Modifier
                .weight(1f)
                .heightIn(min = Spacing.touchTarget)
                .focusRing(rowShape)
                .clip(rowShape)
                .clickable(role = Role.Button, onClickLabel = openLabel, onClick = onSession)
                // The clickable keeps its role and labelled action; one spoken line replaces the parts.
                .clearAndSetSemantics { contentDescription = spoken }
                .padding(vertical = Spacing.xs),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
        ) {
            Column(Modifier.weight(1f, fill = false)) {
                Text(
                    buildAnnotatedString {
                        withStyle(SpanStyle(fontWeight = FontWeight.Bold, fontFeatureSettings = TabularFigures)) {
                            append(tray.added.toString())
                        }
                        withStyle(MaterialTheme.typography.titleMedium.toSpanStyle().copy(color = colors.onSurfaceVariant)) {
                            append(' ')
                            append(pluralStringResource(R.plurals.scan_dock_added, tray.added))
                        }
                    },
                    style = MaterialTheme.typography.headlineSmall,
                    color = colors.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    value.annotated,
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            // Up: the session sheet rises from here.
            Icon(
                painterResource(R.drawable.ic_expand_more),
                contentDescription = null,
                modifier = Modifier.size(24.dp).rotate(180f),
                tint = colors.onSurfaceVariant,
            )
        }
        ReviewButton(toReview, onReview)
    }
}

/** The session line in words for TalkBack, and styled for the screen. */
private data class SessionLine(val text: String, val annotated: androidx.compose.ui.text.AnnotatedString)

/**
 * What the session's added cards are worth in [priceSource]'s market. It tells apart no session yet, nothing priced
 * (never "€0.00") and partly priced ("€48.20 · 2 without a EUR price"). Queued cards aren't worth anything yet.
 */
@Composable
private fun sessionLine(tray: ScanTray, priceSource: PriceSource): SessionLine {
    val colors = MaterialTheme.colorScheme
    val value = tray.value(priceSource)
    val plain = when {
        tray.added == 0 && tray.queued > 0 -> pluralStringResource(R.plurals.scan_session_queued, tray.queued, tray.queued)
        tray.added == 0 -> stringResource(R.string.scan_dock_nothing_yet)
        value.pricedCopies == 0 -> stringResource(R.string.scan_dock_no_price, value.currency)
        else -> null
    }
    if (plain != null) return SessionLine(plain, buildAnnotatedString { append(plain) })
    val amount = Money.format(value.amountMinor, value.currency)
    val unpriced = value.unpricedCopies.takeIf { it > 0 }?.let {
        pluralStringResource(R.plurals.scan_session_unpriced, it, it, value.currency)
    }
    return SessionLine(
        listOfNotNull(amount, unpriced).joinToString(PartSeparator),
        buildAnnotatedString {
            withStyle(SpanStyle(color = colors.onSurface, fontWeight = FontWeight.SemiBold, fontFeatureSettings = TabularFigures)) {
                append(amount)
            }
            if (unpriced != null) {
                append(PartSeparator)
                append(unpriced)
            }
        },
    )
}

/** Review with the queue's count, always: tonal while scans wait, quiet at zero ("Review 0"). */
@Composable
private fun ReviewButton(count: Int, onOpen: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val description = if (count == 0) {
        stringResource(R.string.scan_review_empty_description)
    } else {
        pluralStringResource(R.plurals.scan_review_description, count, count)
    }
    val shape = MaterialTheme.shapes.medium
    OutlinedButton(
        onClick = onOpen,
        modifier = Modifier
            .focusRing(shape)
            .heightIn(min = Spacing.touchTarget)
            .semantics { contentDescription = description },
        shape = shape,
        colors = if (count > 0) {
            ButtonDefaults.outlinedButtonColors(containerColor = colors.secondaryContainer, contentColor = colors.primary)
        } else {
            ButtonDefaults.outlinedButtonColors(contentColor = colors.onSurfaceVariant)
        },
        border = BorderStroke(1.dp, if (count > 0) colors.primary else colors.outline),
        contentPadding = PaddingValues(horizontal = Spacing.md),
    ) {
        Text(stringResource(R.string.scan_review), maxLines = 1)
        Spacer(Modifier.width(Spacing.sm))
        if (count > 0) {
            CountBadge(count)
        } else {
            Text("0", style = MaterialTheme.typography.labelLarge.copy(fontFeatureSettings = TabularFigures))
        }
    }
}

/**
 * The newest decision: thumbnail, a caption (what happened, or the undo/failed notice), the card and its price, and
 * Undo. An added card opens its card screen and its finish, edition and condition are one tap to change; a queued
 * card opens Review. Before any scan, decorative Foilark card backs and one short line on how scanning works.
 */
@Composable
private fun LatestRow(
    tray: ScanTray,
    priceSource: PriceSource,
    introSeen: Boolean,
    pendingReview: Set<Long>?,
    onReviewItem: (Long) -> Unit,
    onOpenCard: (String, String) -> Unit,
    onChange: (LastScan.Added) -> Unit,
    onUndo: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val last = tray.latest
    val removed = tray.removed
    val failed = tray.failed
    // The notice takes the caption's place, so a failed save or an undo never makes the dock taller.
    val notice: Pair<String, Boolean>? = when {
        failed != null -> stringResource(R.string.scan_save_failed, cardTitle(failed)) to true
        removed != null -> stringResource(R.string.scan_removed, cardTitle(removed)) to false
        else -> null
    }

    if (last == null) {
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = LatestRowHeight)
                .padding(vertical = Spacing.sm)
                // Spoken as it changes (a take-back, a failed save), without moving focus off the camera.
                .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(Spacing.md),
        ) {
            CardBacks()
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
                if (notice != null) Caption(notice.first, error = notice.second)
                Text(
                    stringResource(
                        when {
                            removed != null -> R.string.scan_tray_nothing_left
                            // The how-to only until the first scan ever (#162).
                            introSeen -> R.string.scan_tray_ready
                            else -> R.string.scan_dock_first_run
                        },
                    ),
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.onSurfaceVariant,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        return
    }

    val title = cardTitle(last.card)
    // Confirmed or removed in Review since (#275): the row says so instead of still asking for a review.
    val resolved = last is LastScan.Queued && pendingReview != null && last.itemId !in pendingReview
    val openLabel = when (last) {
        is LastScan.Added -> stringResource(R.string.collections_open_card)
        is LastScan.Queued -> stringResource(if (resolved) R.string.scan_queued_resolved else R.string.scan_dock_queued_open)
    }
    val rowShape = MaterialTheme.shapes.medium
    Row(
        Modifier.fillMaxWidth().heightIn(min = LatestRowHeight).padding(vertical = Spacing.xs),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.xs),
    ) {
        Column(
            Modifier
                .weight(1f)
                .focusRing(rowShape)
                .clip(rowShape)
                .clickable(role = Role.Button, onClickLabel = openLabel) {
                    when (last) {
                        is LastScan.Added -> onOpenCard(last.card.cardId, last.card.lang)
                        is LastScan.Queued -> onReviewItem(last.itemId)
                    }
                }
                // Spoken when a card is added, queued or taken back, without moving focus off the camera.
                .semantics { liveRegion = LiveRegionMode.Polite },
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.md)) {
                ScanThumbnail(last.card)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Spacing.xxs)) {
                    when {
                        notice != null -> Caption(notice.first, error = notice.second)
                        last is LastScan.Added -> Caption(stringResource(R.string.scan_added, last.card.setName, languageName(last.card.lang)))
                        last is LastScan.Queued && resolved -> Caption(stringResource(R.string.scan_queued_resolved_caption))
                        last is LastScan.Queued -> Caption(
                            stringResource(R.string.scan_queued, stringResource(reasonText(last.reason))),
                            warning = true,
                        )
                    }
                    Text(
                        last.card.name,
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.onSurface,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    CollectorNumber(
                        localId = last.card.localId,
                        printedTotal = last.card.official,
                        style = MaterialTheme.typography.labelLarge,
                    )
                    when (last) {
                        is LastScan.Added -> {
                            val quote = last.ownQuote(priceSource)
                            Text(
                                if (quote != null) Money.format(quote.amountMinor, quote.currency) else stringResource(R.string.scan_dock_card_no_price),
                                style = if (quote != null) {
                                    MaterialTheme.typography.titleMedium.merge(TextStyle(fontFeatureSettings = TabularFigures))
                                } else {
                                    MaterialTheme.typography.bodyMedium
                                },
                                fontWeight = if (quote != null) FontWeight.Bold else null,
                                color = if (quote != null) colors.onSurface else colors.onSurfaceVariant,
                                maxLines = 1,
                            )
                        }
                        is LastScan.Queued -> Text(
                            stringResource(if (resolved) R.string.scan_queued_resolved else R.string.scan_dock_queued_open),
                            style = MaterialTheme.typography.labelLarge,
                            color = if (resolved) colors.onSurfaceVariant else colors.primary,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.Center) {
            if (last is LastScan.Added) VariantAction(last, title, onChange)
            UndoAction(
                enabled = tray.canUndo,
                description = stringResource(
                    if (last is LastScan.Added) R.string.scan_undo_description else R.string.scan_undo_queued_description,
                    title,
                ),
                onUndo = onUndo,
            )
        }
    }
}

/** "Holo · NM": the copy's finish and condition, a tap away from the variant sheet; "(defaults)" until chosen. */
@Composable
private fun VariantAction(added: LastScan.Added, title: String, onChange: (LastScan.Added) -> Unit) {
    val v = added.variant
    val parts = listOf(stringResource(finishLabel(v.finish)), stringResource(editionLabel(v.edition)), stringResource(conditionLabel(v.condition)))
    val label = parts.joinToString(PartSeparator)
    val shown = if (v.chosen) label else stringResource(R.string.scan_dock_variant_defaults, label)
    val spoken = stringResource(R.string.scan_variant_change_description, title) + ". " + shown
    val shape = MaterialTheme.shapes.medium
    Row(
        Modifier
            .widthIn(max = VariantMaxWidth)
            .heightIn(min = Spacing.touchTarget)
            .focusRing(shape)
            .clip(shape)
            .clickable(role = Role.Button) { onChange(added) }
            .clearAndSetSemantics { contentDescription = spoken }
            .padding(horizontal = Spacing.xs),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(R.string.scan_variant_change),
            Modifier.weight(1f, fill = false),
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.primary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        Icon(
            painterResource(R.drawable.ic_expand_more),
            contentDescription = null,
            modifier = Modifier.size(16.dp),
            tint = MaterialTheme.colorScheme.primary,
        )
    }
}

/** Undo as an icon with its word under it: big enough to hit while the other hand holds the next card. */
@Composable
private fun UndoAction(enabled: Boolean, description: String, onUndo: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.medium
    val tint = if (enabled) colors.primary else colors.onSurface.copy(alpha = 0.38f)
    Column(
        Modifier
            .heightIn(min = Spacing.touchTarget)
            .widthIn(min = UndoWidth)
            .focusRing(shape)
            .clip(shape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onUndo)
            .semantics(mergeDescendants = true) { contentDescription = description }
            .padding(horizontal = Spacing.sm, vertical = Spacing.xxs),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(painterResource(R.drawable.ic_undo), contentDescription = null, modifier = Modifier.size(24.dp), tint = tint)
        Text(stringResource(R.string.scan_undo), style = MaterialTheme.typography.labelMedium, color = tint, maxLines = 1)
    }
}

/** The line above the card: what happened, or the notice in its place. */
@Composable
private fun Caption(text: String, error: Boolean = false, warning: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        color = when {
            error -> colors.error
            warning -> colors.tertiary
            else -> colors.onSurfaceVariant
        },
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
    )
}

/** The card's picture, over its numbered placeholder while it loads or when there is none. */
@Composable
internal fun ScanThumbnail(card: RefCard) {
    Box(Modifier.width(ThumbWidth).aspectRatio(CARD_ASPECT)) {
        CardPlaceholder(card.localId, card.official, Modifier.fillMaxSize())
        AsyncImage(
            model = card.thumbnailUrl,
            contentDescription = null,
            modifier = Modifier.fillMaxSize().clip(MaterialTheme.shapes.small),
            contentScale = ContentScale.Fit,
        )
    }
}

/** Two Foilark card backs, fanned: the empty dock's picture of what goes here. Decorative. */
@Composable
private fun CardBacks() {
    Box(Modifier.width(ThumbWidth + Spacing.sm).clearAndSetSemantics {}) {
        CardBack(Modifier.offset(x = Spacing.sm).rotate(8f), muted = true)
        CardBack(Modifier.rotate(-4f), muted = false)
    }
}

@Composable
private fun CardBack(modifier: Modifier, muted: Boolean) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.small
    Box(
        modifier
            .width(ThumbWidth)
            .aspectRatio(CARD_ASPECT)
            .clip(shape)
            .background(if (muted) colors.surfaceVariant else colors.secondaryContainer)
            .border(1.dp, colors.outlineVariant, shape),
        contentAlignment = Alignment.Center,
    ) {
        if (!muted) LumifoilMark(size = 22.dp)
    }
}

/** Session row: one line of count at default text size, plus the value line and the 48 dp Review button. */
private val SessionRowHeight = 60.dp

/**
 * The latest row's floor, the same empty or full: the stacked variant link and Undo (two 48 dp targets) and padding;
 * the 48 dp thumbnail (67 dp tall) fits inside it.
 */
private val LatestRowHeight = 104.dp

private val ThumbWidth = 48.dp
private val UndoWidth = 56.dp

/** The variant link stays a side note; the card's name keeps the room. */
private val VariantMaxWidth = 98.dp

/** How far down the dock's top hairline reaches: the rounded corners and the top edge. */
private val DockEdgeHeight = 22.dp
