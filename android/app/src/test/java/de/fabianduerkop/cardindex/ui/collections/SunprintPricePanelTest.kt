// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import de.fabianduerkop.cardindex.data.db.CachedPriceEntity
import de.fabianduerkop.cardindex.data.prices.HistoryRange
import de.fabianduerkop.cardindex.data.prices.PriceDirection
import de.fabianduerkop.cardindex.data.prices.PricePoint
import de.fabianduerkop.cardindex.data.prices.PriceQuote
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.PriceVariant
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class SunprintPricePanelTest {
    private val day = LocalDate.of(2026, 12, 1)

    @Test
    fun freeWeekFollowsMarketAndExactPrintingWithoutFallingBack() {
        val eur = CachedPriceEntity(
            "card", PriceSource.CARDMARKET, PriceVariant.NORMAL, "EUR", 115, null, null, null, Instant.EPOCH,
            weekStart = day, weekMinor = "100,101,102,103,104,105,115",
        )
        val usd = eur.copy(source = PriceSource.TCGPLAYER, variant = PriceVariant.HOLO, currency = "USD", weekMinor = "200,,,,,,215")
        val prices = listOf(eur, usd)
        val today = day.plusDays(6)
        val quote = PriceQuote(eur.source, eur.variant, 115, "EUR", null, Instant.EPOCH)
        assertEquals(7, cardWeek(prices, quote, today).size)
        val other = quote.copy(source = usd.source, variant = usd.variant, currency = "USD", amountMinor = 215)
        assertEquals(listOf(PricePoint(day, 200), PricePoint(today, 215)), cardWeek(prices, other, today))
        assertEquals(emptyList<PricePoint>(), cardWeek(prices, other.copy(variant = PriceVariant.NORMAL), today))
        assertEquals(emptyList<PricePoint>(), cardWeek(prices, other.copy(currency = "EUR"), today))
    }

    @Test
    fun missingCurrentQuoteKeepsTheEligiblePublicWeekWithoutMixingPrintingsOrMarkets() {
        val eur = CachedPriceEntity(
            "card", PriceSource.CARDMARKET, PriceVariant.NORMAL, "EUR", null, null, null, null, Instant.EPOCH,
            weekStart = day, weekMinor = "100,,125,,,,",
        )
        val reverse = eur.copy(variant = PriceVariant.REVERSE_HOLO, weekMinor = "900,950,,,,,")
        val usd = eur.copy(source = PriceSource.TCGPLAYER, currency = "USD", weekMinor = "200,225,,,,,")
        val state = CardDetailUiState(prices = listOf(usd, reverse, eur), source = usd.source, priceLoad = PriceLoad.DONE)
        val today = day.plusDays(6)
        val de = state.publicWeek("de", today)
        assertEquals(PriceSource.CARDMARKET, de.source)
        assertEquals(listOf(PricePoint(day, 100), PricePoint(day.plusDays(2), 125)), de.points)
        assertEquals(listOf(200L, 225L), state.publicWeek("en", today).points.map { it.amountMinor })
        assertEquals(emptyList<PricePoint>(), state.copy(prices = listOf(usd, reverse)).publicWeek("de", today).points)
    }

    @Test
    fun sevenDayTabUsesPublicQuotesWhenProMonthsAreUnavailable() {
        val start = LocalDate.of(2026, 12, 8)
        val price = CachedPriceEntity(
            "sv03.5-006", PriceSource.CARDMARKET, PriceVariant.NORMAL, "EUR", 827, null, null, null, Instant.EPOCH,
            weekStart = start, weekMinor = "807,812,812,796,827,827,827",
        )
        val detail = CardDetailUiState(prices = listOf(price), source = price.source, priceLoad = PriceLoad.DONE)
        val chart = detail.publicWeek("en", start.plusDays(6))
        assertEquals(HistoryRange.WEEK, chart.range)
        assertEquals(HistoryStatus.READY, chart.status)
        assertEquals(listOf(807L, 812L, 812L, 796L, 827L, 827L, 827L), chart.points.map { it.amountMinor })
        assertEquals(HistoryStatus.FAILED, detail.copy(priceLoad = PriceLoad.FAILED).publicWeek("en", start.plusDays(6)).status)
    }

    @Test
    fun rangesRunShortestFirstLikeTheMockup() {
        assertEquals(listOf(7L, 30L, 90L, 180L, 365L), HistoryRange.entries.map { it.days })
    }

    @Test
    fun rangeChangeIsSignedByDirection() {
        val up = rangeChange(PricePoint(day, 1000), PricePoint(day.plusDays(30), 1126), "EUR")
        assertEquals(PriceDirection.UP, up.direction)
        assertEquals("+", up.sign)

        val down = rangeChange(PricePoint(day, 1000), PricePoint(day.plusDays(30), 900), "EUR")
        assertEquals(PriceDirection.DOWN, down.direction)
        assertEquals("−", down.sign)

        val flat = rangeChange(PricePoint(day, 1000), PricePoint(day.plusDays(30), 1000), "EUR")
        assertEquals(PriceDirection.FLAT, flat.direction)
        assertEquals(trendPercent(1000, 1000), flat.percent)
    }

    @Test
    fun scrubbingPicksTheIndexOfTheNearestRealDay() {
        val points = listOf(0L, 1L, 10L).map { PricePoint(day.plusDays(it), 100 + it) }
        assertEquals(1, closestIndex(points, 0.3f))
        assertEquals(2, closestIndex(points, 0.6f))
        assertEquals(0, closestIndex(points, -1f))
        assertEquals(2, closestIndex(points, 2f))
    }
}
