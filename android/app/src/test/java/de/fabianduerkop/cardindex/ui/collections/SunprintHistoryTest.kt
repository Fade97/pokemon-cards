// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import de.fabianduerkop.cardindex.data.prices.PricePoint
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class SunprintHistoryTest {
    private val date = LocalDate.of(2026, 12, 1)
    private val samples = listOf(0L, 1L, 10L).map { PricePoint(date.plusDays(it), 100 + it) }

    @Test
    fun sparseHistorySelectsTheNearestCalendarDay() {
        assertEquals(samples[1], closestSample(samples, 0.3f))
        assertEquals(samples[2], closestSample(samples, 0.6f))
    }

    @Test
    fun draggingOutsideKeepsTheEndpoint() {
        assertEquals(samples.first(), closestSample(samples, -0.5f))
        assertEquals(samples.last(), closestSample(samples, 1.5f))
    }
}
