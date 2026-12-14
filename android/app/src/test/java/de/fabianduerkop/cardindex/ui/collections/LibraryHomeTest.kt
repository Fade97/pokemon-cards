// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import de.fabianduerkop.cardindex.data.prices.CollectionValue
import de.fabianduerkop.cardindex.data.prices.currency
import de.fabianduerkop.cardindex.model.PriceSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The single Collection home that replaced the Sets and binders manager and the standalone wishlist. */
class LibraryHomeTest {
    @Test
    fun theRememberedManagerSectionOpensTheMatchingTab() {
        assertEquals(LibraryPage.SAVED, libraryPageFor(CollectionsView.WISHLIST))
        assertEquals(LibraryPage.COLLECTIONS, libraryPageFor(CollectionsView.SETS))
        assertEquals(LibraryPage.COLLECTIONS, libraryPageFor(CollectionsView.BINDERS))
    }

    @Test
    fun aStoredTabRestoresItself() {
        LibraryPage.entries.forEach { page ->
            assertEquals(page, libraryPageFor(page.storedView()))
        }
    }

    @Test
    fun onlyCopiesInTwoOrMoreBindersAreShared() {
        assertEquals(0, sharedCopies(emptyMap()))
        assertEquals(0, sharedCopies(mapOf(1L to setOf(10L, 11L), 2L to setOf(12L))))
        // Copy 10 sits in both binders, copy 11 in all three: two shared copies, each counted once.
        assertEquals(2, sharedCopies(mapOf(1L to setOf(10L, 11L), 2L to setOf(10L, 11L), 3L to setOf(11L, 13L))))
    }

    @Test
    fun binderSumAddsOnlyTheTotalsCurrency() {
        val eur = PriceSource.CARDMARKET
        val usd = PriceSource.TCGPLAYER
        val values = listOf(
            CollectionValue(40_000, eur, 0, 3),
            CollectionValue(33_812, eur, 1, 2),
            CollectionValue(9_999, usd, 0, 1),
        )
        assertEquals(73_812L, binderSumMinor(values, eur.currency))
        assertEquals(0L, binderSumMinor(emptyList(), eur.currency))
    }

    @Test
    fun theReviewShortcutShowsOnlyWhileScansWait() {
        assertNull(pendingReviewBadge(0))
        assertEquals(2, pendingReviewBadge(2))
    }
}
