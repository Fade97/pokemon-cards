// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.prices.PriceDirection
import de.fabianduerkop.cardindex.data.prices.WeeklyChange
import de.fabianduerkop.cardindex.data.prices.PublicWeeklyChange
import de.fabianduerkop.cardindex.data.prices.WeeklyTrend
import de.fabianduerkop.cardindex.model.Money
import de.fabianduerkop.cardindex.ui.components.JoinedText
import de.fabianduerkop.cardindex.ui.theme.Spacing
import kotlin.math.abs

/** "1,20 € (12 %)": the size of the change without a sign; the percentage only from a start above zero. */
private fun WeeklyChange.magnitude(): String {
    val amount = Money.format(abs(deltaMinor), currency)
    return percentChange(startMinor, endMinor)?.let { "$amount ($it)" } ?: amount
}

/** The expanded copy row also reports coverage when only some copies have a comparison. */
@Composable
private fun weeklyChangeParts(trend: WeeklyTrend): List<String> {
    val main = when (trend) {
        is WeeklyChange -> amountText(trend)
        is PublicWeeklyChange -> weeklyChangeShortText(trend)
    }
    if (!trend.partial) return listOf(main)
    return listOf(
        main,
        pluralStringResource(R.plurals.weekly_change_covered, trend.pricedCopies, trend.coveredCopies, trend.pricedCopies),
    )
}

/** Keep the period and coverage in TalkBack even when the visible badge has only a percentage. */
@Composable
internal fun weeklyChangeDescription(trend: WeeklyTrend): String {
    val magnitude = when (trend) {
        is WeeklyChange -> trend.magnitude()
        is PublicWeeklyChange -> weeklyChangeShortText(trend).removePrefix("+").removePrefix("−")
    }
    val main = when (trend.direction) {
        PriceDirection.UP -> stringResource(R.string.weekly_change_up_description, magnitude)
        PriceDirection.DOWN -> stringResource(R.string.weekly_change_down_description, magnitude)
        PriceDirection.FLAT -> stringResource(R.string.weekly_change_flat_description)
    }
    if (!trend.partial) return main
    val covered = pluralStringResource(
        R.plurals.weekly_change_covered_description,
        trend.pricedCopies,
        trend.coveredCopies,
        trend.pricedCopies,
    )
    return "$main, $covered"
}

@Composable
private fun amountText(change: WeeklyChange): String {
    val sign = if (change.direction == PriceDirection.UP) "+" else "−"
    return when (change.direction) {
        PriceDirection.FLAT -> stringResource(R.string.weekly_change_flat)
        else -> {
            val amount = sign + Money.format(abs(change.deltaMinor), change.currency)
            val percent = percentChange(change.startMinor, change.endMinor)?.let { " ($sign$it)" }.orEmpty()
            stringResource(R.string.weekly_change, amount + percent)
        }
    }
}

/** A zero starting value has no percentage. Only the Pro history can have this case. */
internal fun weeklyChangeShortText(trend: WeeklyTrend): String =
    trendPercent(trend.startMinor, trend.endMinor)
        ?: if (trend is WeeklyChange) Money.format(trend.deltaMinor, trend.currency) else "–"

@Composable
internal fun WeeklyChangeLine(
    change: WeeklyTrend,
    modifier: Modifier = Modifier,
    textAlign: TextAlign? = null,
    short: Boolean = false,
) {
    val description = weeklyChangeDescription(change)
    val icon = when (change.direction) {
        PriceDirection.UP -> R.drawable.ic_trend_up
        PriceDirection.DOWN -> R.drawable.ic_trend_down
        PriceDirection.FLAT -> R.drawable.ic_trend_flat
    }
    // The arrow grows with the text, so it stays readable at large font sizes.
    val iconSize = with(LocalDensity.current) { MaterialTheme.typography.bodySmall.fontSize.toDp() } + 2.dp
    Row(modifier.clearAndSetSemantics { contentDescription = description }, verticalAlignment = Alignment.CenterVertically) {
        Icon(
            painterResource(icon),
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(iconSize),
        )
        Spacer(Modifier.width(Spacing.xxs))
        JoinedText(
            if (short) listOf(weeklyChangeShortText(change)) else weeklyChangeParts(change),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = textAlign,
        )
    }
}
