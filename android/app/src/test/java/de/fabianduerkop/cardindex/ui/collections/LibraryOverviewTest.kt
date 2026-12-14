// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import de.fabianduerkop.cardindex.data.db.CachedPriceEntity
import de.fabianduerkop.cardindex.data.db.CardEntity
import de.fabianduerkop.cardindex.data.db.CardSetEntity
import de.fabianduerkop.cardindex.data.db.CollectionSummary
import de.fabianduerkop.cardindex.data.db.CopyWithCard
import de.fabianduerkop.cardindex.data.db.OwnedCopyEntity
import de.fabianduerkop.cardindex.data.db.SetCompletion
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.model.CollectionKind
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.PriceVariant
import de.fabianduerkop.cardindex.model.Region
import java.time.Instant
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LibraryOverviewTest {
    private val set = CardSetEntity("base", "Base", "Series", "en", 10, Region.INTERNATIONAL)
    private val binder = CollectionSummary(1, "Favorites", null, CollectionKind.CUSTOM, 2)
    private val empty = CollectionSummary(3, "Trade", null, CollectionKind.CUSTOM, 0)
    private val market = PriceSource.CARDMARKET

    private fun copy(id: Long, number: String, language: String = "en", quantity: Int = 1): CopyWithCard {
        val card = CardEntity("base-$number", set.id, number, "Card $number", language, null, null, null)
        return CopyWithCard(
            OwnedCopyEntity(id, "u$id", card.id, language, quantity, createdAt = Instant.EPOCH),
            card, set,
        )
    }

    private val completion = SetCompletion(set.id, set.name, set.region, set.printedTotal, 2, 4)

    @Test
    fun publicPercentagesFollowThePrintAndTheWeightedCollection() {
        val today = LocalDate.of(2026, 12, 14)
        val first = copy(1, "3", quantity = 3)
        val second = copy(2, "4")
        val price = CachedPriceEntity(
            first.card.id, market, PriceVariant.NORMAL, "EUR", 90, null, null, null, Instant.EPOCH,
            weekAgoMinor = 100, weekAgoDate = today.minusDays(7),
        )
        val other = price.copy(cardId = second.card.id, trend = 75, weekAgoMinor = 50)
        val prices = LibraryPrices(market, listOf(price, other).groupBy { it.cardId }, emptyMap(), today)
        val row = prices.row(first.card, total = 10, quantity = 3, set = null)
        assertEquals(trendPercent(100, 90), weeklyChangeShortText(row.weekly!!))
        val value = CollectionValue(345, market, unpricedCopies = 0, pricedCopies = 4)
        val change = prices.change(listOf(first.copy, second.copy), value) as LibraryChange.Week
        assertEquals(trendPercent(350, 345), weeklyChangeShortText(change.trend))
    }

    @Test
    fun overlappingBindersDoNotInflateTheValueOrSetProgress() {
        val copies = listOf(copy(1, "3", quantity = 2), copy(2, "3", "de"), copy(3, "12"))
        val price = CachedPriceEntity("base-3", market, PriceVariant.NORMAL, "EUR", 150L, null, null, null, Instant.EPOCH)
        val state = collectionOverview(
            CollectionsBase(emptyList(), emptySet(), copies, listOf(completion), listOf(binder, binder.copy(id = 2), empty)),
            mapOf(price.cardId to listOf(price)), market, null, mapOf(1L to setOf(1L), 2L to setOf(1L)), OwnPhotos(),
        )
        assertEquals(450L, state.value?.amountMinor)
        // The two copies in both binders are each worth 150, but they enter the overall total once.
        val expected = CollectionValue(300L, market, unpricedCopies = 0, pricedCopies = 2)
        assertEquals(expected, state.binderValues.getValue(1L))
        assertEquals(expected, state.binderValues.getValue(2L))
        assertEquals(CollectionValue.empty(market), state.binderValues.getValue(empty.id))
        assertEquals(4, state.totalCopies)
        val item = state.homeSets.single()
        assertEquals(state.value, item.value)
        assertEquals(1, item.progress.base)
        assertEquals(1, item.progress.secret)
        assertEquals(3, state.collections.size)
        assertEquals(setOf(1L, 2L), state.covers.keys)
    }

    @Test
    fun emptyBindersAreAccessibleBeforeTheFirstCard() {
        val state = collectionOverview(
            CollectionsBase(emptyList(), emptySet(), emptyList(), emptyList(), listOf(empty)),
            emptyMap(), market, null, emptyMap(), OwnPhotos(),
        )
        assertEquals(empty, state.collections.single())
        assertNull(state.covers[empty.id])
        assertEquals(CollectionValue.empty(market), state.binderValues.getValue(empty.id))
        assertEquals(emptyList<SetRowUi>(), state.homeSets)
    }

    @Test
    fun binderCoverageUsesTheSelectedMarketEvenWhenTheSetListIsFiltered() {
        val en = copy(1, "3", quantity = 2)
        val de = copy(2, "3", "de")
        val usd = PriceSource.TCGPLAYER
        val euro = CachedPriceEntity(en.card.id, market, PriceVariant.NORMAL, "EUR", 150L, null, null, null, Instant.EPOCH)
        val dollar = euro.copy(source = usd, currency = "USD", trend = 210L)
        val state = collectionOverview(
            CollectionsBase(
                listOf("en", "de"), setOf("de"), listOf(en, de), emptyList(),
                listOf(binder.copy(cards = 3), binder.copy(id = 2, cards = 1)),
            ),
            mapOf(en.card.id to listOf(euro, dollar)), usd, null, mapOf(1L to setOf(1L, 2L), 2L to setOf(2L)), OwnPhotos(),
        )
        assertEquals(CollectionValue(420L, usd, unpricedCopies = 1, pricedCopies = 2), state.binderValues.getValue(1L))
        assertEquals(CollectionValue(0L, usd, unpricedCopies = 1, pricedCopies = 0), state.binderValues.getValue(2L))
    }

    @Test
    fun pinnedSetLeadsWithoutDuplicatingTheSet() {
        val first = SetRowUi(completion, emptySet())
        val pinned = first.copy(completion = completion.copy(setId = "pinned"))
        val state = CollectionsUiState(sets = listOf(first, pinned), featured = pinned, featuredPinned = true)
        assertEquals(listOf(pinned, first), state.homeSets)
    }
}
