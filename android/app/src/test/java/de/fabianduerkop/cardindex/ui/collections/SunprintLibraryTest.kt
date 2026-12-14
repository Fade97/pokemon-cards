// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import de.fabianduerkop.cardindex.data.db.CachedPriceEntity
import de.fabianduerkop.cardindex.data.db.CardEntity
import de.fabianduerkop.cardindex.data.db.OwnedCopyEntity
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.data.prices.PriceHistoryCodec
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.PriceVariant
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SunprintLibraryTest {
    private val today = LocalDate.of(2026, 12, 24)
    private val source = PriceSource.CARDMARKET
    private val variant = PriceVariant.NORMAL
    private val print = CardEntity("set-9", "set", "009", "Nine", "en", null, null, null)
    private val cached = CachedPriceEntity(print.id, source, variant, "EUR", 100, null, null, null, Instant.EPOCH)

    @Test
    fun browsingWrapsInTheDisplayedOrderAndDistinguishesLanguages() {
        val en = print.key
        val de = en.copy(language = "de")
        val third = PrintKey("set-10", "en")
        val order = listOf(de, third, en)
        assertEquals(en to third, browseNeighbours(order, de))
        assertEquals(third to de, browseNeighbours(order, en))
        assertNull(browseNeighbours(listOf(en), en))
        assertNull(browseNeighbours(order, en.copy(language = "fr")))
    }

    @Test
    fun searchHitUsesTheOwnedFinishInThatLanguageOnly() {
        val copy = OwnedCopyEntity(
            cardId = print.id, cardLanguage = "en", finish = Finish.REVERSE_HOLO, createdAt = Instant.EPOCH,
        )
        val reverse = cached.copy(variant = PriceVariant.REVERSE_HOLO, trend = 500)
        val market = LibraryPrices(
            source, mapOf(print.id to listOf(cached, reverse)), emptyMap(), today, mapOf(print.key to copy),
        )
        assertEquals(500L, market.row(print, 165, 1, null).quote?.amountMinor)
        assertEquals(100L, market.row(print.copy(language = "de"), 165, 0, null).quote?.amountMinor)
    }

    private fun row(vararg daysAgo: Long): LibraryRow {
        val series = PriceHistoryCodec.entity(
            print.id, source, variant, YearMonth.from(today),
            daysAgo.map { today.minusDays(it) to 100L - it },
        )
        return LibraryPrices(
            source, mapOf(print.id to listOf(cached)), mapOf(print.id to listOf(series)), today,
        ).row(print, 165, 1, null)
    }

    @Test
    fun onlyCurrentMultiDayHistoryGetsASparkline() {
        assertTrue(row().points.isEmpty())
        assertTrue(row(0).points.isEmpty())
        assertTrue(row(20, 19).points.isEmpty())
        assertEquals(listOf(95L, 100L), row(0, 5).points.map { it.amountMinor })
    }

    @Test
    fun sortKeepsUnpricedLastAndComparesValuesWithinAMarket() {
        val nine = row()
        val ten = nine.copy(card = print.copy(localId = "10", numberKey = "10"), quote = null)
        val dollar = nine.copy(quote = nine.quote!!.copy(currency = "USD", amountMinor = 5000))
        val high = nine.copy(quote = nine.quote.copy(amountMinor = 200))
        assertEquals(listOf(high, nine, dollar, ten), listOf(ten, dollar, nine, high).ordered(LibrarySort.VALUE, "EUR"))
        assertEquals(listOf(nine, ten), listOf(ten, nine).ordered(LibrarySort.NUMBER, "EUR"))
    }
}
