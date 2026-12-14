// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.zIndex
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.db.CollectionSummary
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.data.prices.WeeklyTrend
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.Region
import de.fabianduerkop.cardindex.ui.components.CardImage
import de.fabianduerkop.cardindex.ui.components.CompletionBar
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.Spacing
import de.fabianduerkop.cardindex.ui.theme.TabularFigures

/*
 * The Sunprint home's collection rows (ADR 0014): flat list entries in the rhythm of [LibraryEntry] (gutter, 82 dp,
 * hairline), one for a set and one for a binder. Each is one button for TalkBack.
 */

/** The entry's title, as [LibraryEntry] sets a card name. */
@Composable
private fun entryTitleStyle(): TextStyle =
    MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight(705), letterSpacing = (-0.025).em)

/** The entry's muted meta line, as [LibraryEntry] sets "199/165 · EN". */
@Composable
private fun entryMetaStyle(): TextStyle =
    MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Medium, fontFeatureSettings = TabularFigures)

/** The flat, tappable frame both entries share: gutter, row of at least 82 dp, hairline under it. */
@Composable
private fun EntryFrame(
    spoken: String,
    onClickLabel: String,
    onClick: () -> Unit,
    content: @Composable RowScope.() -> Unit,
) {
    val narrow = libraryNarrow()
    Column(
        Modifier
            .fillMaxWidth()
            .focusRing(MaterialTheme.shapes.small, gap = (-2).dp)
            .clickable(role = Role.Button, onClickLabel = onClickLabel, onClick = onClick)
            .clearAndSetSemantics { contentDescription = spoken }
            .padding(horizontal = Spacing.gutter),
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 82.dp).padding(vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(if (narrow) 8.dp else 12.dp),
        ) { content() }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}

/**
 * A set on the home (`.entry`): a small fan of owned cards, the name, "87/165 · +2 secret · 30 copies", a thin
 * completion bar, and on the right the value with what it covers when not every copy is priced.
 */
@Composable
internal fun LibrarySetEntry(row: SetRowUi, onClick: () -> Unit, change: WeeklyTrend? = null, pinned: Boolean = false) {
    val set = row.completion
    val progress = row.progress
    val price = entryPrice(row.value, set.copies, row.source)
    val copies = set.copies.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.collections_cards_count, it, it) }
    val region = if (set.region == Region.JP) stringResource(R.string.collections_region_jp) else null
    val spoken = listOfNotNull(
        pluralStringResource(R.plurals.collections_set_row, set.printedTotal, set.name, progress.base, set.printedTotal),
        stringResource(R.string.collections_main_set_description),
        copies,
        secretDescription(progress),
        if (set.region == Region.JP) stringResource(R.string.collections_region_jp_description) else null,
    ).plus(price.spoken).plus(
        listOfNotNull(
            change?.let { weeklyChangeDescription(it) },
            if (pinned) stringResource(R.string.collections_featured_pinned_description) else null,
        ),
    ).joinToString(", ")
    val pinnedLabel = if (pinned) stringResource(R.string.collections_featured_pinned) else null
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val meta = buildAnnotatedString {
        append(progressText(progress.base, set.printedTotal, countColor = MaterialTheme.colorScheme.onSurface))
        listOfNotNull(secretText(progress), copies, region, pinnedLabel).forEach { append(" · "); append(it) }
    }

    EntryFrame(spoken, stringResource(R.string.collections_open_set), onClick) {
        SetFan(row, compact = libraryNarrow())
        Column(Modifier.weight(1f)) {
            Text(set.name, style = entryTitleStyle(), maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(
                meta,
                style = entryMetaStyle(),
                color = muted,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 4.dp),
            )
            CompletionBar(
                progress.base,
                set.printedTotal,
                Modifier.padding(top = 7.dp).widthIn(max = 160.dp),
            )
            change?.let { WeeklyChangeLine(it, Modifier.padding(top = 5.dp), short = true) }
        }
        EntryValue(price)
    }
}

/** How the owned cards of a set entry lie, back to front: (index into the art, x offset in dp, rotation). */
private fun fanPoses(count: Int): List<Triple<Int, Int, Float>> = when (count) {
    1 -> listOf(Triple(0, 0, 0f))
    2 -> listOf(Triple(1, 6, 9f), Triple(0, -4, -4f))
    else -> listOf(Triple(1, -8, -11f), Triple(2, 8, 12f), Triple(0, 0, 0f))
}

/**
 * Up to three owned cards of the set (newest in front), fanned in a slot about as wide as a [LibraryEntry]
 * thumbnail; one straight card when [compact]. A hollow card while the set has no art. Decorative.
 */
@Composable
private fun SetFan(row: SetRowUi, compact: Boolean) {
    val art = row.art.take(if (compact) 1 else 3)
    val cardWidth = if (compact) 38.dp else 36.dp
    Box(Modifier.width(if (compact) 38.dp else 52.dp), contentAlignment = Alignment.Center) {
        if (art.isEmpty()) {
            CoverThumb(null, OwnPhotos(), width = cardWidth)
            return@Box
        }
        fanPoses(art.size).forEachIndexed { z, (index, x, angle) ->
            val card = art[index]
            CardImage(
                card = card,
                localId = card.localId,
                printedTotal = row.completion.printedTotal,
                modifier = Modifier
                    .zIndex(z.toFloat())
                    .offset(x = x.dp)
                    .rotate(angle)
                    .width(cardWidth),
            )
        }
    }
}

/**
 * A binder on the home: its cover (the picked or most valuable card, or a hollow binder while empty), the name, its
 * description when it has one, the copy count, and its value on the right like a set's.
 */
@Composable
internal fun LibraryBinderEntry(
    collection: CollectionSummary,
    cover: BinderCover?,
    photos: OwnPhotos,
    value: CollectionValue,
    onClick: () -> Unit,
) {
    val count = pluralStringResource(R.plurals.collections_cards_count, collection.cards, collection.cards)
    val description = collection.description?.trim()?.takeIf { it.isNotEmpty() }
    // An empty binder is worth nothing yet, said as an amount so the column stays aligned.
    val price = if (collection.cards == 0) {
        EntryPrice(Money.format(0, value.currency), caveat = null)
    } else {
        entryPrice(value, collection.cards, value.source)
    }
    val spoken = listOfNotNull(collection.name, description, count).plus(price.spoken).joinToString(", ")
    val muted = MaterialTheme.colorScheme.onSurfaceVariant

    EntryFrame(spoken, stringResource(R.string.collections_open_collection), onClick) {
        // Centred in the set fan's slot, so titles line up down a mixed list.
        Box(Modifier.width(if (libraryNarrow()) 38.dp else 52.dp), contentAlignment = Alignment.Center) {
            CoverThumb(cover?.copy, photos, width = 38.dp, emptyIcon = R.drawable.ic_binder)
        }
        Column(Modifier.weight(1f)) {
            Text(collection.name, style = entryTitleStyle(), maxLines = 2, overflow = TextOverflow.Ellipsis)
            description?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = muted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
            Text(count, style = entryMetaStyle(), color = muted, modifier = Modifier.padding(top = 4.dp))
        }
        EntryValue(price)
    }
}

/** What an entry's value column shows: the amount, and what it covers or why there is none. */
private data class EntryPrice(val amount: String?, val caveat: String?) {
    /** Spoken parts: a partial value says how much it covers before its amount, as the set rows do (#250). */
    val spoken: List<String>
        get() = listOfNotNull(caveat, amount)
}

/**
 * The value of [copies] copies on [source]'s market: the amount, with the priced share under it when not every copy
 * has a price, or "No … price" in its place when none has (#218, #250). Nothing for an entry without copies.
 */
@Composable
private fun entryPrice(value: CollectionValue?, copies: Int, source: PriceSource): EntryPrice {
    val priced = value?.takeIf { it.pricedCopies > 0 }
    val amount = priced?.let { Money.format(it.amountMinor, it.currency) }
    val caveat = when {
        copies > 0 && priced == null -> stringResource(R.string.collections_not_priced, stringResource(source.marketName()))
        priced != null && priced.unpricedCopies > 0 ->
            pluralStringResource(R.plurals.collections_set_value_coverage, priced.totalCopies, priced.pricedCopies, priced.totalCopies)
        else -> null
    }
    return EntryPrice(amount, caveat)
}

/** The right-aligned value column both entries end in; "–" over the caveat when nothing is priced. */
@Composable
private fun EntryValue(price: EntryPrice) {
    val (amount, caveat) = price
    if (amount == null && caveat == null) return
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Column(horizontalAlignment = Alignment.End, modifier = Modifier.widthIn(min = 59.dp, max = 132.dp)) {
        Text(
            amount ?: "–",
            style = MaterialTheme.typography.titleSmall.merge(MoneyStyle).copy(fontWeight = FontWeight(705), letterSpacing = (-0.025).em),
            color = if (amount == null) muted else MaterialTheme.colorScheme.onSurface,
            textAlign = TextAlign.End,
            maxLines = 1,
        )
        caveat?.let {
            Text(
                it,
                style = MaterialTheme.typography.labelSmall,
                color = muted,
                textAlign = TextAlign.End,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}
