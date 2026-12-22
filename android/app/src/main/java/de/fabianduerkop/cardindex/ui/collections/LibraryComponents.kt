// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.prices.PriceDirection
import de.fabianduerkop.cardindex.data.prices.PricePoint
import de.fabianduerkop.cardindex.data.prices.PublicWeeklyChange
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.LocalLibraryTools
import de.fabianduerkop.cardindex.ui.components.CARD_ASPECT
import de.fabianduerkop.cardindex.ui.components.CardImage
import de.fabianduerkop.cardindex.ui.components.DemoBrandWidth
import de.fabianduerkop.cardindex.ui.components.DemoHeaderHeight
import de.fabianduerkop.cardindex.ui.components.LocalVideoDemo
import de.fabianduerkop.cardindex.ui.components.LumifoilMark
import de.fabianduerkop.cardindex.ui.components.LumifoilWordmark
import de.fabianduerkop.cardindex.ui.components.collectorNumberDescription
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.components.numberWithTotal
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing
import de.fabianduerkop.cardindex.ui.theme.TabularFigures
import java.time.LocalDate
import java.util.Locale

/*
 * The Sunprint library pieces (design/mockups/sunprint, ADR 0014) shared by the collection home and search: the app bar
 * with round actions, the price row with thumbnail, sparkline, price and change, and the fanned cards of the hero.
 */

/** Tight letter spacing of the study's headings and money (`letter-spacing: -.04em`). */
private val Tight = (-0.04).em

/** The money figures: weight 760 in the study, with natural spacing around the decimal separator. */
internal val MoneyStyle = TextStyle(fontWeight = FontWeight(760), letterSpacing = Tight)

/** Whether the screen is narrow enough that the study drops the sparkline and the fan (`@container (max-width:299px)`). */
@Composable
internal fun libraryNarrow(): Boolean {
    val density = LocalDensity.current
    val width = LocalWindowInfo.current.containerSize.width / density.density
    return width < 300 || width / density.fontScale < 290
}

/**
 * The study's app bar: the wordmark (or [title] on search), then round actions. Pads for the status bar and cutouts
 * itself, since the library screens draw their own header instead of a Material top bar.
 */
@Composable
internal fun LibraryHeader(
    title: String?,
    modifier: Modifier = Modifier,
    navigation: (@Composable () -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit,
) {
    val branded = title == null && LocalVideoDemo.current
    Row(
        modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
            .padding(
                start = when {
                    branded -> DemoBrandWidth
                    navigation == null -> Spacing.gutter
                    else -> Spacing.xs
                },
                end = Spacing.gutter - 3.dp,
                top = if (branded) 0.dp else 7.dp,
            )
            .heightIn(min = if (branded) DemoHeaderHeight else Spacing.touchTarget),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        navigation?.invoke()
        Box(Modifier.weight(1f)) {
            if (title == null) {
                if (!branded) LumifoilWordmark()
            } else {
                Text(
                    title,
                    style = MaterialTheme.typography.headlineSmall.copy(fontSize = 23.sp, letterSpacing = Tight),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.semantics { heading() },
                )
            }
        }
        actions()
    }
}

/** The light/dark switch and settings that end every library app bar, from [LocalLibraryTools]. */
@Composable
internal fun RowScope.LibraryToolActions() {
    val tools = LocalLibraryTools.current
    RoundAction(
        if (tools.dark) R.drawable.ic_sun else R.drawable.ic_moon,
        stringResource(if (tools.dark) R.string.library_light else R.string.library_dark),
        onClick = tools.toggle,
    )
    RoundAction(R.drawable.ic_nav_settings, stringResource(R.string.nav_settings), onClick = tools.settings)
}

/** A 42 dp round tinted button (`.round`), with a 48 dp touch area. */
@Composable
internal fun RoundAction(@DrawableRes icon: Int, description: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Box(
        modifier
            .minimumInteractiveComponentSize()
            .size(42.dp)
            .focusRing(CircleShape)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(21.dp))
    }
}

/** A change as the row and the hero show it: [text] beside an arrow in the direction's colour, [spoken] for TalkBack. */
internal data class ChangeLabel(val text: String, val direction: PriceDirection, val spoken: String)

/** Pro: the real change between two history amounts, "+12 %", spoken "+12 % since 14 Nov 2026". */
@Composable
internal fun amountChange(startMinor: Long, endMinor: Long, currency: String, since: LocalDate): ChangeLabel {
    val direction = PriceDirection.of(startMinor, endMinor)
    val text = trendPercent(startMinor, endMinor) ?: Money.format(endMinor - startMinor, currency)
    return ChangeLabel(text, direction, stringResource(R.string.history_change, text, formatDate(since)))
}

/** Show the percentage, and include the week and coverage in the spoken label. */
@Composable
internal fun weeklyLabel(trend: PublicWeeklyChange): ChangeLabel =
    ChangeLabel(weeklyChangeShortText(trend), trend.direction, weeklyChangeDescription(trend))

/** The row's change: the Pro history it draws as its sparkline, else the weekly percentage, else nothing. */
@Composable
internal fun LibraryRow.changeLabel(): ChangeLabel? {
    if (points.size >= 2) {
        return amountChange(points.first().amountMinor, points.last().amountMinor, quote?.currency.orEmpty(), points.first().date)
    }
    return weekly?.let { weeklyLabel(it) }
}

@Composable
internal fun PriceDirection.color(): Color = when (this) {
    PriceDirection.UP -> LumifoilTheme.colors.positive
    PriceDirection.DOWN -> MaterialTheme.colorScheme.error
    PriceDirection.FLAT -> MaterialTheme.colorScheme.onSurfaceVariant
}

@DrawableRes
internal fun PriceDirection.icon(): Int = when (this) {
    PriceDirection.UP -> R.drawable.ic_trend_up
    PriceDirection.DOWN -> R.drawable.ic_trend_down
    PriceDirection.FLAT -> R.drawable.ic_trend_flat
}

/** The arrow and figure (`.gain`); with [pill] on the mint or rose chip of the hero. Silent: callers speak [ChangeLabel.spoken]. */
@Composable
internal fun ChangeMark(label: ChangeLabel, modifier: Modifier = Modifier, pill: Boolean = false) {
    val color = label.direction.color()
    val style = MaterialTheme.typography.labelSmall.copy(
        fontSize = if (pill) 13.sp else 12.sp,
        fontWeight = FontWeight(680),
        fontFeatureSettings = TabularFigures,
    )
    val iconSize = with(LocalDensity.current) { style.fontSize.toDp() } + 1.dp
    Row(
        modifier
            .then(
                if (pill) {
                    Modifier.clip(RoundedCornerShape(8.dp)).background(color.copy(alpha = 0.14f)).padding(horizontal = 7.dp, vertical = 5.dp)
                } else {
                    Modifier
                },
            )
            .clearAndSetSemantics { },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Icon(painterResource(label.direction.icon()), contentDescription = null, tint = color, modifier = Modifier.size(iconSize))
        Text(label.text, style = style, color = color, maxLines = 1)
    }
}

/** A 30-day line (`.spark`) from real Pro history only, coloured by its direction. Days placed by date. */
@Composable
internal fun Sparkline(points: List<PricePoint>, modifier: Modifier = Modifier, width: Dp = 54.dp) {
    if (points.size < 2) return
    val color = PriceDirection.of(points.first().amountMinor, points.last().amountMinor).color()
    Canvas(modifier.size(width, 28.dp).clearAndSetSemantics { }) {
        val stroke = 1.7.dp.toPx()
        val firstDay = points.first().date.toEpochDay()
        val span = (points.last().date.toEpochDay() - firstDay).coerceAtLeast(1).toFloat()
        val low = points.minOf { it.amountMinor }
        val high = points.maxOf { it.amountMinor }
        val range = (high - low).coerceAtLeast(1).toFloat()
        val top = 2.dp.toPx()
        val usable = size.height - top - stroke
        val path = Path()
        points.forEachIndexed { i, p ->
            val x = (p.date.toEpochDay() - firstDay) / span * (size.width - stroke) + stroke / 2
            val y = top + usable - (p.amountMinor - low) / range * usable
            if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        drawPath(path, color, style = Stroke(stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

/**
 * One card of a list (`.entry`): thumbnail, name, "199/165 · EN · ×2", the 30-day sparkline, the price and its change.
 * One button for TalkBack. A price in another currency than the list total's is muted and says it's not in it.
 */
@Composable
internal fun LibraryEntry(
    row: LibraryRow,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    totalCurrency: String? = null,
    showSet: Boolean = false,
    ownedMark: Boolean = showSet,
    preferOwnPhoto: Boolean = false,
    enabled: Boolean = true,
    dense: Boolean = false,
    divider: Boolean = true,
    /** An extra fact after the details, e.g. Saved's "You own it now". */
    note: String? = null,
    /** Saved's Remove: a visible button and the same TalkBack action; [removeLabel] names it. */
    onRemove: (() -> Unit)? = null,
    removeLabel: String? = null,
) {
    val card = row.card
    val quote = row.quote
    val change = row.changeLabel()
    val outside = quote != null && totalCurrency != null && quote.currency != totalCurrency
    val price = quote?.let { Money.format(it.amountMinor, it.currency) }
    val notInTotal = if (outside) stringResource(R.string.collections_quote_not_in_total, totalCurrency.orEmpty()) else null
    val language = languageName(card.language)
    val owned = row.quantity.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.card_owned_copies, it, it) }
    val spoken = listOfNotNull(
        card.name,
        collectorNumberDescription(card.localId, row.total),
        row.setName?.takeIf { showSet },
        language,
        owned,
        price ?: stringResource(R.string.price_none),
        notInTotal,
        change?.spoken,
        note,
    ).joinToString(", ")
    val details = listOfNotNull(
        numberWithTotal(card.localId, row.total),
        row.setName?.takeIf { showSet },
        card.language.uppercase(Locale.ROOT),
        row.quantity.takeIf { it > 1 || (ownedMark && it > 0) }?.let { "×$it" },
    ).joinToString(" · ")
    val narrow = libraryNarrow()
    Column(
        modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.5f)
            .focusRing(MaterialTheme.shapes.small, gap = (-2).dp)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .clearAndSetSemantics {
                contentDescription = spoken
                if (onRemove != null) {
                    customActions = listOf(CustomAccessibilityAction(removeLabel.orEmpty()) { onRemove(); true })
                }
            }
            .padding(horizontal = Spacing.gutter),
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = if (dense) 64.dp else 82.dp).padding(vertical = if (dense) 6.dp else 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(if (narrow) 8.dp else 12.dp),
        ) {
            CardImage(
                card = card,
                localId = card.localId,
                printedTotal = row.total,
                modifier = Modifier.width(43.dp),
                ownPhoto = row.ownPhoto,
                preferOwnPhoto = preferOwnPhoto,
            )
            Column(Modifier.weight(1f)) {
                Text(
                    card.name,
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight(705), letterSpacing = (-0.025).em),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    details,
                    style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight.Medium, fontFeatureSettings = TabularFigures),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp),
                )
                note?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.labelSmall.copy(fontWeight = FontWeight(640)),
                        color = MaterialTheme.colorScheme.secondary,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            }
            if (!narrow) Sparkline(row.points)
            Column(horizontalAlignment = Alignment.End, modifier = Modifier.widthIn(min = 59.dp, max = 132.dp)) {
                Text(
                    price ?: "–",
                    style = MaterialTheme.typography.titleSmall.merge(MoneyStyle).copy(fontWeight = FontWeight(705), letterSpacing = (-0.025).em),
                    color = if (outside || price == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                    textAlign = TextAlign.End,
                    maxLines = 1,
                )
                change?.let { ChangeMark(it, Modifier.padding(top = 4.dp)) }
                notInTotal?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.End,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            }
            if (onRemove != null) {
                Box(
                    Modifier
                        .minimumInteractiveComponentSize()
                        .focusRing(CircleShape)
                        .clip(CircleShape)
                        .clickable(role = Role.Button, onClick = onRemove),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        painterResource(R.drawable.ic_close),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(20.dp),
                    )
                }
            }
        }
        if (divider) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}

/** How the three cards of a fan lie (`.fan .art`): offset in card widths and heights, and rotation. */
private val FanPoses = listOf(
    Triple(-0.35f, 0.07f, -16f),
    Triple(0.35f, 0.06f, 22f),
    Triple(0f, 0f, 5f),
)

/**
 * The hero's fan of up to three overlapping cards, back to front. [card] draws one of them; the box is
 * decorative and silent.
 */
@Composable
internal fun CardFan(count: Int, modifier: Modifier = Modifier, cardWidth: Float = 0.56f, card: @Composable (Int, Modifier) -> Unit) {
    if (count <= 0) return
    BoxWithConstraints(modifier.clearAndSetSemantics { }) {
        val width = maxWidth * cardWidth
        val height = width / CARD_ASPECT
        // One card lies straight-ish in the middle; two take the outer poses.
        val poses = when (count) {
            1 -> listOf(FanPoses[2])
            2 -> FanPoses.take(2)
            else -> FanPoses
        }
        val density = LocalDensity.current
        poses.forEachIndexed { index, (dx, dy, angle) ->
            card(
                index,
                Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 7.dp)
                    .width(width)
                    .graphicsLayer {
                        translationX = with(density) { (width * dx).toPx() }
                        translationY = with(density) { (height * dy).toPx() }
                        rotationZ = angle
                    }
                    .shadow(8.dp, MaterialTheme.shapes.small, ambientColor = FanShadow, spotColor = FanShadow),
            )
        }
    }
}

private val FanShadow = Color(0x8836192B)

/** Keep this decorative slot transparent until the image loads. Failed images are replaced by the caller. */
@Composable
internal fun FanCard(image: Any, modifier: Modifier, onError: () -> Unit) {
    AsyncImage(
        model = image,
        contentDescription = null,
        contentScale = ContentScale.Crop,
        modifier = modifier.aspectRatio(CARD_ASPECT).clip(MaterialTheme.shapes.small),
        onError = { onError() },
    )
}

/**
 * An original Foilark card back for the empty library: the foil edge around an ink panel with the coral mark. Never
 * a real card's back.
 */
@Composable
internal fun FoilarkCardBack(modifier: Modifier = Modifier) {
    val foil = LumifoilTheme.colors.foil
    val ink = MaterialTheme.colorScheme.primary
    val shape = MaterialTheme.shapes.small
    Box(
        modifier
            .aspectRatio(CARD_ASPECT)
            .clip(shape)
            .background(Brush.linearGradient(foil, start = Offset.Zero, end = Offset.Infinite))
            .padding(5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .fillMaxSize()
                .clip(RoundedCornerShape(4.dp))
                .background(ink),
            contentAlignment = Alignment.Center,
        ) {
            // A quiet diagonal sheen, so the panel reads as a printed surface rather than a hole.
            Canvas(Modifier.fillMaxSize()) {
                drawRect(
                    Brush.linearGradient(
                        listOf(Color.White.copy(alpha = 0f), Color.White.copy(alpha = 0.09f), Color.White.copy(alpha = 0f)),
                        start = Offset(0f, size.height * 0.2f),
                        end = Offset(size.width, size.height * 0.8f),
                    ),
                )
            }
            BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                LumifoilMark(size = maxWidth * 0.42f)
            }
        }
    }
}

/** The small count chip of a tab (`.count`). */
@Composable
internal fun CountChip(count: Int) {
    Text(
        count.toString(),
        style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = TabularFigures),
        color = MaterialTheme.colorScheme.onSurface,
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .padding(horizontal = 6.dp, vertical = 2.dp),
    )
}
