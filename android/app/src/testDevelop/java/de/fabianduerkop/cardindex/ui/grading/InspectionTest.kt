// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs

class InspectionTest {
    private val even = Borders(50, 50, 50, 50)
    private val clean = Review(even, emptyList(), reviewed = true)

    private fun card(b: Borders = even): IntArray = IntArray(W * H) {
        val x = it % W
        val y = it / W
        if (x in b.left until W - b.right && y in b.top until H - b.bottom) 0x888888 else 0x153687
    }

    @Test fun unequalMarginsHaveTheRightOrientation() {
        val measured = checkNotNull(Frame(card(Borders(60, 40, 35, 65))).borders())
        assertEquals(60, measured.horizontal)
        assertEquals(35, measured.vertical)
        assertEquals(15, measured.imbalance)
    }

    @Test fun weakOrConflictingMeasurementsRequireManualInspection() {
        assertNull(Frame(IntArray(W * H) { 0xAAAAAA }).borders())
        assertNull(consensus(listOf(null, even, null)))
        assertNull(consensus(listOf(even, even, even.copy(bottom = 62))))
        assertEquals(even, consensus(listOf(even, null, even)))
    }

    @Test fun uniformAndClippedFramesCannotGetAGrade() {
        assertEquals(Problem.GLARE, Frame(IntArray(W * H) { 0xffffff }).quality())
        assertEquals(Problem.DARK, Frame(IntArray(W * H)).quality())
        assertEquals(Problem.BLUR, Frame(IntArray(W * H) { 0x555555 }).quality())
    }

    @Test fun rejectRepeatedLightingAndWrongFace() {
        val a = doubleArrayOf(20.0, 40.0, 160.0, 220.0)
        assertEquals(Problem.LIGHT, compareShots(a, a))
        assertEquals(Problem.DIFFERENT, compareShots(a, a.reversedArray()))
        assertNull(compareShots(a, doubleArrayOf(30.0, 45.0, 155.0, 210.0)))
    }

    @Test fun highlightsAndPersistentWhiteStockAreCandidatesOnly() {
        val flat = card()
        for (x in 16..29) for (y in 5..10) flat[y * W + x] = 0xffffff
        val side = flat.clone()
        for (x in 300..460) side[600 * W + x] = 0xffffff
        val report = inspect(listOf(Frame(flat), Frame(side), Frame(flat)), front = true)
        assertTrue(report.marks.any { it.type == Defect.CORNER && it.x < 40 && it.y < 20 })
        assertTrue(report.marks.any { it.type == Defect.LINE && it.light == 1 && abs(it.y - 600) < 3 })
        assertTrue(report.marks.all { it.verdict == Verdict.CHECK })
        assertNull(grade(report.copy(reviewed = true), clean))
    }

    @Test fun repeatedInkDoesNotCountAsAScratch() {
        val pixel = card()
        for (x in 300..460) pixel[600 * W + x] = 0xffffff
        val report = inspect(List(3) { Frame(pixel) }, front = false)
        assertTrue(report.marks.isEmpty())
    }

    @Test fun asymmetricCornerLossIsDistinctFromNormalRounding() {
        val pixels = card()
        for (y in 0..50) for (x in 0..50) {
            for (v in listOf(y, H - 1 - y)) for (u in listOf(x, W - 1 - x)) {
                if (x + y < (if (u == x && v == y) 48 else 32)) pixels[v * W + u] = 0x050505
            }
        }
        val report = inspect(List(3) { Frame(pixels) }, front = false)
        val corner = report.marks.single { it.type == Defect.CORNER }
        assertTrue(corner.x < 50 && corner.y < 50)
    }

    @Test fun finishIsIndependentOfDamageAndBothSidesMustBeChecked() {
        assertNull(grade(clean, clean.copy(reviewed = false)))
        assertNull(grade(clean.copy(borders = null), clean))
        assertEquals(8..10, grade(clean.copy(foil = Foil.REVERSE), clean))
        assertEquals(6..8, grade(clean, clean.copy(borders = Borders(65, 35, 50, 50))))
        val mark = Mark(20, 20, Defect.CORNER, Verdict.SEVERE)
        assertEquals(2..4, grade(clean, clean.copy(marks = listOf(mark))))
        assertEquals(1..2, grade(clean, clean.copy(marks = listOf(mark, mark.copy(x = 900)))))
        assertEquals(8..10, grade(clean.copy(marks = listOf(mark.copy(verdict = Verdict.DISMISS))), clean))
    }
}
