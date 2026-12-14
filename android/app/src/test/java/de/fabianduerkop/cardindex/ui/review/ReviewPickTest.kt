// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.review

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReviewPickTest {
    private val queue = listOf(1L, 2L, 3L)
    private fun pick(requested: Long?, written: Set<Long> = emptySet(), skipped: Set<Long> = emptySet()) =
        pickReviewItem(queue, { it }, requested, written, skipped)

    @Test
    fun withoutRequestTheOldestOpenItemComesFirst() {
        assertEquals(1L, pick(null).current)
        assertEquals(2L, pick(null, written = setOf(1L)).current)
        assertEquals(3L, pick(null, written = setOf(1L), skipped = setOf(2L)).current)
    }

    @Test
    fun theRequestedItemIsShownEvenWithOlderItemsWaiting() {
        val p = pick(2L)
        assertEquals(2L, p.current)
        assertTrue(p.requested)
        assertFalse(p.requestedGone)
    }

    @Test
    fun aRequestedItemThatLeftTheQueueIsReportedNotReplaced() {
        val p = pick(7L)
        assertNull(p.current)
        assertTrue(p.requestedGone)
    }

    @Test
    fun afterHandlingTheRequestedItemHereTheQueueContinuesOldestFirst() {
        // Confirmed: the queue's next emission drops it, Review moves on without reporting it gone.
        assertEquals(1L, pickReviewItem(listOf(1L, 3L), { it }, 2L, written = setOf(2L), skipped = emptySet()).current)
        assertFalse(pickReviewItem(listOf(1L, 3L), { it }, 2L, written = setOf(2L), skipped = emptySet()).requestedGone)
        assertEquals(1L, pick(2L, skipped = setOf(2L)).current)
    }

    @Test
    fun undoingTheRequestedItemShowsItAgain() {
        // Undo takes the item out of written: it is the requested one again.
        assertEquals(2L, pick(2L, written = emptySet()).current)
    }
}
