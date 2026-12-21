// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.cos

/** Local bright ridges under raking light. Ignore ink edges already visible in diffuse light. */
private fun Frame.ridge(x: Int, y: Int, dx: Int, dy: Int) =
    gray(x, y) - maxOf(gray(x - dx, y - dy), gray(x + dx, y + dy))

private data class Candidate(val mark: Mark, val strength: Int)

private fun lines(flat: Frame, side: Frame, light: Int): List<Candidate> {
    val out = mutableListOf<Candidate>()
    // Sample along 12 directions at 15° intervals. A bright point by itself is not a scratch.
    val angles = List(12) { i ->
        val angle = Math.PI * i / 12
        val nx = (4 * cos(angle)).roundToInt()
        val ny = (4 * sin(angle)).roundToInt()
        val offsets = (-8..8).map { k ->
            (2 * k * -sin(angle)).roundToInt() to (2 * k * cos(angle)).roundToInt()
        }
        Triple(nx, ny, offsets)
    }
    for (y in 26 until H - 26 step 2) for (x in 26 until W - 26 step 2) {
        if (side.gray(x, y) - flat.gray(x, y) < 22) continue
        if (maxOf(side.ridge(x, y, 4, 0), side.ridge(x, y, 0, 4)) < 22) continue
        for ((nx, ny, offsets) in angles) {
            if (side.ridge(x, y, nx, ny) < 22) continue
            var hits = 0
            var printed = 0
            for ((dx, dy) in offsets) {
                val u = x + dx
                val v = y + dy
                if (side.ridge(u, v, nx, ny) > 16) hits++
                // Allow slight registration errors between captures.
                if (abs(flat.gray(u + nx, v + ny) - flat.gray(u - nx, v - ny)) > 22 ||
                    flat.ridge(u, v, nx, ny) > 15) printed++
            }
            if (hits >= 13 && printed <= 4) {
                out += Candidate(Mark(x, y, Defect.LINE, light = light), hits - printed)
                break
            }
        }
    }
    return out
}

private fun Frame.whiteAgainstRim(x: Int, y: Int, innerX: Int, innerY: Int): Boolean {
    val c = get(x, y)
    val min = minOf(red(c), green(c), blue(c))
    return min > 150 && maxOf(red(c), green(c), blue(c)) - min < 38 &&
        luma(c) - gray(innerX, innerY) > 48
}

/** Exposed white stock against a darker rim, persistent under at least two lights. */
private fun rim(frames: List<Frame>): List<Candidate> {
    val out = mutableListOf<Candidate>()
    for (edge in Edge.entries) {
        val vertical = edge == Edge.LEFT || edge == Edge.RIGHT
        val length = if (vertical) H else W
        for (start in 6 until length - 12 step 6) {
            var count = 0
            var sx = 0
            var sy = 0
            for (p in start until start + 6) for (d in 3..19) {
                val x = when (edge) {
                    Edge.LEFT -> d
                    Edge.RIGHT -> W - 1 - d
                    else -> p
                }
                val y = when (edge) {
                    Edge.TOP -> d
                    Edge.BOTTOM -> H - 1 - d
                    else -> p
                }
                val ix = x.coerceIn(28, W - 29)
                val iy = y.coerceIn(28, H - 29)
                if (frames[0].whiteAgainstRim(x, y, ix, iy) &&
                    (frames[1].whiteAgainstRim(x, y, ix, iy) || frames[2].whiteAgainstRim(x, y, ix, iy))) {
                    count++
                    sx += x
                    sy += y
                }
            }
            if (count >= 8) {
                val kind = if (start < 95 || start > length - 95) Defect.CORNER else Defect.EDGE
                out += Candidate(Mark(sx / count, sy / count, kind), count)
            }
        }
    }
    return out
}

/**
 * Compare the four silhouettes instead of assuming a fixed rounding radius. Follow the mat inward
 * on parallel diagonals. A chipped corner must recede on adjacent tracks in two different lights.
 */
private fun corners(frames: List<Frame>): List<Candidate> {
    fun point(corner: Int, x: Int, y: Int) =
        (if (corner % 2 == 0) x else W - 1 - x) to (if (corner < 2) y else H - 1 - y)
    val votes = IntArray(4)
    for (frame in frames) {
        val runs = IntArray(4)
        val longest = IntArray(4)
        for (shift in -24..24 step 2) {
            val depths = List<Int?>(4) { corner ->
                fun sample(x: Int, y: Int): Int {
                    val (u, v) = point(corner, x, y)
                    return frame[u, v]
                }
                val mat = sample(1, 1)
                if (contrast(mat, sample(35, 35)) < 36) return@List null
                val dx = maxOf(0, shift)
                val dy = maxOf(0, -shift)
                (1..38).firstOrNull { d ->
                    contrast(mat, sample(d + dx, d + dy)) >= 25 &&
                        contrast(mat, sample(d + dx + 1, d + dy + 1)) >= 25
                }
            }
            val valid = depths.filterNotNull().sorted()
            val reference = if (valid.size >= 3) valid[1] else null
            for (i in 0..3) {
                val depth = depths[i]
                runs[i] = if (reference != null && depth != null && depth >= reference + 5) runs[i] + 1 else 0
                longest[i] = maxOf(longest[i], runs[i])
            }
        }
        for (i in 0..3) if (longest[i] >= 3) votes[i]++
    }
    return (0..3).filter { votes[it] >= 2 }.map {
        val (x, y) = point(it, 18, 18)
        Candidate(Mark(x, y, Defect.CORNER), 120)
    }
}

private fun List<Candidate>.strongest(): List<Mark> {
    val kept = mutableListOf<Mark>()
    for ((mark) in sortedByDescending { it.strength }) {
        if (kept.none { abs(it.x - mark.x) < 65 && abs(it.y - mark.y) < 65 }) kept += mark
        if (kept.size == 8) break
    }
    return kept
}

/** Compare small highlights in the traditional art window and text box. Full art needs manual review. */
private fun foil(frames: List<Frame>): Foil {
    fun sparkle(from: Int, to: Int): Double {
        var changed = 0
        var total = 0
        for (y in from until to step 3) for (x in 155 until W - 155 step 3) {
            val flat = frames[0].gray(x, y)
            val a = frames[1].gray(x, y)
            val b = frames[2].gray(x, y)
            if (maxOf(a, b) > flat + 38 && abs(a - b) > 42 &&
                maxOf(a, b) > 165 && abs(frames[0].ridge(x, y, 4, 0)) < 18) changed++
            total++
        }
        return changed.toDouble() / total
    }
    val art = sparkle(250, 780)
    val body = sparkle(902, 1425)
    return when {
        art > .025 && art > body * 3 -> Foil.HOLO
        body > .025 && body > art * 3 -> Foil.REVERSE
        minOf(art, body) > .05 -> Foil.FULL
        else -> Foil.UNKNOWN
    }
}

internal fun inspect(frames: List<Frame>, front: Boolean): Review {
    require(frames.size == 3)
    val scratches = lines(frames[0], frames[1], 1) + lines(frames[0], frames[2], 2)
    return Review(
        consensus(frames.map { it.borders() }),
        (corners(frames) + rim(frames)).strongest() + scratches.strongest(),
        if (front) foil(frames) else Foil.UNKNOWN,
    )
}
