// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class PercentChangeTest {
    @Test
    fun badgesUseSignedPercentagesAndLocale() {
        assertEquals("+12.6%", trendPercent(1000, 1126, Locale.US))
        assertEquals("−1.4%", trendPercent(350, 345, Locale.US))
        assertEquals("0%", trendPercent(100, 100, Locale.US))
        assertEquals("<0.1%", trendPercent(68400, 68420, Locale.US))
        assertEquals("+2,5%", trendPercent(200, 205, Locale.GERMANY)?.replace("\u00a0", ""))
        assertNull(trendPercent(0, 100, Locale.US))
    }

    @Test
    fun aChangeThatRoundsToZeroPercentHasNoPercentage() {
        // 684,00 € to 684,20 €: +0.03 %, which would read "+0 %" next to an up arrow (#173).
        assertNull(percentChange(68_400, 68_420))
        assertNull(percentChange(100, 100))
        assertNull(percentChange(0, 50))
        assertNotNull(percentChange(1_000, 1_001))
        assertNotNull(percentChange(100, 112))
    }
}
