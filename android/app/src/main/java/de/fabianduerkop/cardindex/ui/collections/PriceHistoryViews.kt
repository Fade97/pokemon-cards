// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import android.text.format.DateFormat
import androidx.annotation.StringRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.prices.HistoryRange
import de.fabianduerkop.cardindex.data.prices.PriceDirection
import de.fabianduerkop.cardindex.data.prices.PricePoint
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.ui.UiLocale
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.Spacing
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.util.Locale
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import kotlin.math.abs
import kotlin.math.roundToInt

enum class HistoryStatus {
    /** Fetching the range for the first time. */
    LOADING,
    READY,

    /** The backend could not be reached; cached history (if any) is shown. */
    FAILED,

    /** The backend refused the Pro token (or there is none). */
    REFUSED,
}

/**
 * A Pro chart for one range and currency. With no Pro state the card uses its free week instead. [source] is
 * the market the points come from, so a card's chart is only drawn under a big price of that market.
 */
data class HistoryUiState(
    val range: HistoryRange,
    val points: List<PricePoint>,
    val currency: String,
    val status: HistoryStatus,
    val source: PriceSource? = null,
)

/** The range control's short label (Sunprint): 7D 1M 3M 6M 1Y. */
@StringRes
internal fun HistoryRange.shortLabel(): Int = when (this) {
    HistoryRange.WEEK -> R.string.library_week
    HistoryRange.MONTH -> R.string.library_month
    HistoryRange.QUARTER -> R.string.library_quarter
    HistoryRange.HALF_YEAR -> R.string.library_half_year
    HistoryRange.YEAR -> R.string.library_year
}

/** Spoken alternatives for the compact range buttons. */
@StringRes
internal fun HistoryRange.spokenLabel(): Int = when (this) {
    HistoryRange.WEEK -> R.string.library_seven_days
    HistoryRange.MONTH -> R.string.history_range_month
    HistoryRange.QUARTER -> R.string.history_range_quarter
    HistoryRange.HALF_YEAR -> R.string.library_six_months
    HistoryRange.YEAR -> R.string.history_range_year
}

/**
 * The Sunprint change pill: an arrow and a percentage ("+12.6%") on a tint of the
 * direction colour. The arrow and the sign carry the direction, not the colour alone; TalkBack hears [description].
 */
@Composable
internal fun TrendBadge(text: String, direction: PriceDirection, description: String, modifier: Modifier = Modifier) {
    val color = direction.color()
    val iconSize = with(LocalDensity.current) { 13.sp.toDp() } + 1.dp
    Row(
        modifier
            .clearAndSetSemantics { contentDescription = description }
            .clip(RoundedCornerShape(8.dp))
            .background(color.copy(alpha = 0.13f))
            .padding(horizontal = 7.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Icon(painterResource(direction.icon()), contentDescription = null, tint = color, modifier = Modifier.size(iconSize))
        Text(text, color = color, style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold))
    }
}

/** The change over a range of real points: the percentage pill and its companion currency amount. */
internal data class RangeChange(val direction: PriceDirection, val sign: String, val amount: String, val percent: String?)

internal fun rangeChange(first: PricePoint, last: PricePoint, currency: String): RangeChange {
    val delta = last.amountMinor - first.amountMinor
    val direction = PriceDirection.of(first.amountMinor, last.amountMinor)
    val sign = when (direction) {
        PriceDirection.UP -> "+"
        PriceDirection.DOWN -> "−"
        PriceDirection.FLAT -> ""
    }
    return RangeChange(direction, sign, Money.format(abs(delta), currency), trendPercent(first.amountMinor, last.amountMinor))
}

/** The monetary delta remains visible to Pro users alongside the percentage. */
@Composable
internal fun HistoryAmount(start: Long, end: Long, currency: String) {
    if (start <= 0) return // RangeBadge already shows the amount without a percentage baseline.
    val delta = end - start
    val amount = (if (delta > 0) "+" else "") + Money.format(delta, currency)
    Text(amount, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** The pill of [rangeChange]: the signed percentage, or the signed amount when there is none. */
@Composable
internal fun RangeBadge(points: List<PricePoint>, currency: String, modifier: Modifier = Modifier) {
    val change = rangeChange(points.first(), points.last(), currency)
    val short = change.percent ?: (change.sign + change.amount)
    TrendBadge(
        text = short,
        direction = change.direction,
        description = stringResource(R.string.history_change, short, formatDate(points.first().date)),
        modifier = modifier,
    )
}

/**
 * The Sunprint range control: five equal segments, the chosen one on a tint. Each is a 48 dp target around a 34 dp
 * pill; TalkBack reads them as one group of choices with spoken lengths ("30 days").
 */
@Composable
internal fun RangeSelector(selected: HistoryRange, onRange: (HistoryRange) -> Unit, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().selectableGroup(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        HistoryRange.entries.forEach { range ->
            val chosen = range == selected
            val short = stringResource(range.shortLabel())
            val spoken = stringResource(range.spokenLabel())
            Box(
                Modifier
                    .weight(1f)
                    .heightIn(min = Spacing.touchTarget)
                    .focusRing(RoundedCornerShape(11.dp), gap = 0.dp)
                    .selectable(selected = chosen, role = Role.RadioButton, onClick = { onRange(range) })
                    .semantics { contentDescription = spoken },
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .height(34.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(if (chosen) MaterialTheme.colorScheme.surfaceVariant else Color.Transparent),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        short,
                        style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                        color = if (chosen) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        modifier = Modifier.clearAndSetSemantics {},
                    )
                }
            }
        }
    }
}

/** The note a chart shows instead of a plot with fewer than two days, or under it while offline. */
@StringRes
internal fun HistoryStatus.note(): Int = when (this) {
    HistoryStatus.LOADING -> R.string.history_loading
    HistoryStatus.FAILED -> R.string.history_failed
    HistoryStatus.REFUSED -> R.string.history_refused
    HistoryStatus.READY -> R.string.history_empty
}

/** A quiet note in the plot's place, so the range control under it does not jump while a range loads. */
@Composable
internal fun PlotPlaceholder(text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().heightIn(min = PlotHeight + 22.dp).padding(vertical = Spacing.sm), contentAlignment = Alignment.Center) {
        Text(
            text,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun HistoryNote(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = Spacing.sm),
    )
}

/**
 * The portfolio chart of the collections screen in the card detail's form: the change pill (or the scrubbed day),
 * the plot, the range control under it.
 */
@Composable
internal fun PriceHistoryBlock(state: HistoryUiState, onRange: (HistoryRange) -> Unit, modifier: Modifier = Modifier) {
    Column(modifier) {
        val points = state.points
        var selected by remember(points, state.currency, state.range) { mutableStateOf<Int?>(null) }
        if (points.size >= 2) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                val pick = selected?.let(points::getOrNull)
                if (pick == null) {
                    RangeBadge(points, state.currency)
                    Box(Modifier.padding(start = Spacing.sm)) {
                        HistoryAmount(points.first().amountMinor, points.last().amountMinor, state.currency)
                    }
                } else {
                    val reading = formatDate(pick.date) + " · " + Money.format(pick.amountMinor, state.currency)
                    TextAction(
                        reading + " ×",
                        onClick = { selected = null },
                        contentDescription = stringResource(R.string.history_clear_selection, reading),
                    )
                }
            }
            HistoryPlot(points, state.currency, selected, { selected = it }, Modifier.padding(top = Spacing.sm))
            if (state.status == HistoryStatus.FAILED) HistoryNote(stringResource(R.string.history_offline))
        } else {
            PlotPlaceholder(stringResource(state.status.note()))
        }
        RangeSelector(state.range, { selected = null; onRange(it) }, Modifier.padding(top = Spacing.xs))
    }
}

/**
 * The relative change without sign, e.g. `12 %` in the user's locale; null from a start of zero, and for a change
 * that would round to `0 %`, which would contradict the arrow and the amount next to it (#173).
 */
internal fun percentChange(from: Long, to: Long): String? {
    if (from <= 0) return null
    val ratio = BigDecimal.valueOf(abs(to - from)).divide(BigDecimal.valueOf(from), 3, RoundingMode.HALF_UP)
    if (ratio.signum() == 0) return null
    val format = NumberFormat.getPercentInstance().apply { maximumFractionDigits = if (ratio < BigDecimal("0.1")) 1 else 0 }
    return format.format(ratio)
}

/** Signed percentage for badges. For very small moves, the arrow gives the direction alongside "<0.1%". */
internal fun trendPercent(from: Long, to: Long, locale: Locale = Locale.getDefault(Locale.Category.FORMAT)): String? {
    if (from <= 0) return null
    val format = NumberFormat.getPercentInstance(locale).apply { maximumFractionDigits = 1 }
    if (from == to) return format.format(0)
    val ratio = BigDecimal.valueOf(abs(to - from)).divide(BigDecimal.valueOf(from), 3, RoundingMode.HALF_UP)
    if (ratio.signum() == 0) return "<" + format.format(BigDecimal("0.001"))
    return (if (to > from) "+" else "−") + format.format(ratio)
}

// The study's 118 dp plot also includes the date labels below the line.
internal val PlotHeight = 92.dp

/** "14 Dec" in the app's locale, for the plot's axis. */
internal fun formatShortDate(date: LocalDate): String {
    val locale = UiLocale.current
    return date.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, "dMMM"), locale))
}

/**
 * The Sunprint soft area plot (#17): the line over a range with a wash under it, three dashed rules, and the first,
 * middle and last date under it. Days are placed by date, so a gap in the data shows as a longer segment and no price
 * is ever drawn for a day without one. Touching or dragging picks the nearest real day ([selected], an index into
 * [points]), as do the arrow keys, Home and End, and TalkBack's adjust gestures on its slider semantics. Up green,
 * down red; the badge above also says "+" or "−", so colour is never the only signal.
 */
@Composable
internal fun HistoryPlot(
    points: List<PricePoint>,
    currency: String,
    selected: Int?,
    onSelect: (Int?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val min = points.minOf { it.amountMinor }
    val max = points.maxOf { it.amountMinor }
    val colors = MaterialTheme.colorScheme
    val line = PriceDirection.of(points.first().amountMinor, points.last().amountMinor).color()
    val rule = colors.outlineVariant
    val pin = colors.onSurfaceVariant
    val paper = colors.surface
    val last = points.lastIndex
    val current = selected?.coerceIn(0, last) ?: last
    val description = stringResource(
        R.string.history_chart_description,
        formatDate(points.first().date),
        formatDate(points.last().date),
        Money.format(points.first().amountMinor, currency),
        Money.format(points.last().amountMinor, currency),
        Money.format(min, currency),
        Money.format(max, currency),
    )
    val reading = formatDate(points[current].date) + ", " + Money.format(points[current].amountMinor, currency)
    val step: (Int) -> Unit = { to -> onSelect(to.coerceIn(0, last)) }
    val firstDay = points.first().date.toEpochDay()
    val midDate = LocalDate.ofEpochDay(firstDay + (points.last().date.toEpochDay() - firstDay) / 2)
    Column(modifier.fillMaxWidth()) {
        Canvas(
            Modifier
                .fillMaxWidth()
                .height(PlotHeight)
                .focusRing(RoundedCornerShape(8.dp))
                .onFocusChanged { if (!it.hasFocus && selected != null) onSelect(null) }
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionLeft -> step(current - 1)
                        Key.DirectionRight -> step(current + 1)
                        Key.MoveHome -> step(0)
                        Key.MoveEnd -> step(last)
                        Key.Escape -> onSelect(null)
                        else -> return@onPreviewKeyEvent false
                    }
                    true
                }
                .semantics {
                    contentDescription = description
                    stateDescription = reading
                    progressBarRangeInfo = ProgressBarRangeInfo(current.toFloat(), 0f..last.toFloat(), steps = (last - 1).coerceAtLeast(0))
                    setProgress { value ->
                        step(value.roundToInt())
                        true
                    }
                }
                .focusable()
                .pointerInput(points) {
                    detectTapGestures(onPress = { onSelect(closestIndex(points, it.x / size.width)) })
                }
                .pointerInput(points) {
                    detectHorizontalDragGestures { change, _ ->
                        onSelect(closestIndex(points, change.position.x / size.width))
                    }
                },
        ) {
            val dot = 4.7.dp.toPx()
            val top = dot + 1.dp.toPx()
            val bottom = size.height - dot - 1.dp.toPx()
            val span = (points.last().date.toEpochDay() - firstDay).coerceAtLeast(1)
            fun x(p: PricePoint) = (p.date.toEpochDay() - firstDay).toFloat() / span * size.width
            fun y(p: PricePoint) =
                if (max == min) (top + bottom) / 2 else bottom - (p.amountMinor - min).toFloat() / (max - min) * (bottom - top)

            val dashes = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 4.dp.toPx()))
            listOf(top, (top + bottom) / 2, bottom).forEach {
                drawLine(rule, Offset(0f, it), Offset(size.width, it), strokeWidth = 1.dp.toPx(), pathEffect = dashes)
            }
            val path = Path().apply {
                points.forEachIndexed { i, p -> if (i == 0) moveTo(x(p), y(p)) else lineTo(x(p), y(p)) }
            }
            val area = Path().apply {
                addPath(path)
                lineTo(x(points.last()), bottom)
                lineTo(x(points.first()), bottom)
                close()
            }
            drawPath(area, Brush.verticalGradient(listOf(line.copy(alpha = 0.18f), line.copy(alpha = 0.01f)), startY = top, endY = bottom))
            drawPath(path, line, style = Stroke(2.65.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            val center = Offset(x(points[current]), y(points[current]))
            if (selected != null) {
                drawLine(pin, Offset(center.x, 0f), Offset(center.x, bottom), strokeWidth = 1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx())))
            }
            drawCircle(paper, dot + 1.dp.toPx(), center)
            drawCircle(line, dot - 1.dp.toPx(), center)
        }
        Row(Modifier.fillMaxWidth().padding(top = Spacing.xs).clearAndSetSemantics {}) {
            val style = MaterialTheme.typography.labelSmall
            Text(formatShortDate(points.first().date), style = style, color = pin, modifier = Modifier.weight(1f))
            Text(formatShortDate(midDate), style = style, color = pin, textAlign = TextAlign.Center, modifier = Modifier.weight(1f))
            Text(formatShortDate(points.last().date), style = style, color = pin, textAlign = TextAlign.End, modifier = Modifier.weight(1f))
        }
    }
}

/** The index of the real day nearest to [fraction] of the calendar span; see [closestSample]. */
internal fun closestIndex(points: List<PricePoint>, fraction: Float): Int {
    val first = points.first().date.toEpochDay()
    val day = first + (points.last().date.toEpochDay() - first) * fraction.coerceIn(0f, 1f).toDouble()
    return points.indices.minBy { abs(points[it].date.toEpochDay() - day) }
}

/** The x axis is calendar time. Never invent a price on a day without a snapshot. */
internal fun closestSample(points: List<PricePoint>, fraction: Float): PricePoint = points[closestIndex(points, fraction)]
