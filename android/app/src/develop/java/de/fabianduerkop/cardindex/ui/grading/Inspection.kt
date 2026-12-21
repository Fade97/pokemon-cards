// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sqrt

// Pixels in the rectified image. 20 samples per nominal mm, not a claim about optical resolution.
internal const val W = 1260
internal const val H = 1760

internal enum class Edge { LEFT, RIGHT, TOP, BOTTOM }

internal data class Borders(val left: Int, val right: Int, val top: Int, val bottom: Int) {
    fun ratio(a: Int, b: Int) = (100.0 * a / (a + b)).roundToInt()
    val horizontal get() = ratio(left, right)
    val vertical get() = ratio(top, bottom)
    val imbalance get() = maxOf(abs(horizontal - 50), abs(vertical - 50))
    operator fun get(edge: Edge) = when (edge) {
        Edge.LEFT -> left
        Edge.RIGHT -> right
        Edge.TOP -> top
        Edge.BOTTOM -> bottom
    }
    fun adjusted(edge: Edge, distance: Int) = when (edge) {
        Edge.LEFT -> copy(left = distance)
        Edge.RIGHT -> copy(right = distance)
        Edge.TOP -> copy(top = distance)
        Edge.BOTTOM -> copy(bottom = distance)
    }
}

internal enum class Defect { LINE, CORNER, EDGE, SURFACE }
internal enum class Verdict { CHECK, DISMISS, LIGHT, CLEAR, SEVERE }
internal data class Mark(
    val x: Int,
    val y: Int,
    val type: Defect,
    val verdict: Verdict = Verdict.CHECK,
    val light: Int = 0,
)
internal enum class Foil { UNKNOWN, STANDARD, HOLO, REVERSE, FULL }

internal data class Review(
    val borders: Borders?,
    val marks: List<Mark>,
    val foil: Foil = Foil.UNKNOWN,
    val reviewed: Boolean = false,
)

/** Draft Dev rubric. A foil effect is a printing characteristic and never a defect. */
internal fun grade(front: Review, back: Review): IntRange? {
    val sides = listOf(front, back)
    val marks = sides.flatMap { it.marks }
    if (sides.any { !it.reviewed } || marks.any { it.verdict == Verdict.CHECK }) return null
    val offset = maxOf(front.borders?.imbalance ?: return null, back.borders?.imbalance ?: return null)
    val ceiling = when {
        offset <= 5 -> 10
        offset <= 10 -> 9
        offset <= 15 -> 8
        offset <= 20 -> 7
        else -> 6
    }
    val wear = marks.fold(0) { total, mark ->
        total + when (mark.verdict) {
            Verdict.LIGHT -> 1
            Verdict.CLEAR -> 3
            Verdict.SEVERE -> 6
            else -> 0
        }
    }
    val upper = minOf(ceiling, 10 - wear).coerceAtLeast(2)
    return maxOf(1, upper - 2)..upper
}

internal fun red(c: Int) = (c ushr 16) and 255
internal fun green(c: Int) = (c ushr 8) and 255
internal fun blue(c: Int) = c and 255
internal fun luma(c: Int) = (red(c) * 77 + green(c) * 150 + blue(c) * 29) shr 8
internal fun contrast(a: Int, b: Int) =
    maxOf(abs(red(a) - red(b)), abs(green(a) - green(b)), abs(blue(a) - blue(b)))

internal class Frame(private val pixels: IntArray) {
    init { require(pixels.size == W * H) }
    operator fun get(x: Int, y: Int) = pixels[y * W + x]
    fun gray(x: Int, y: Int) = luma(get(x, y))

    /** Require detail across the card, not just a sharp silhouette or a single line of text. */
    fun quality(): Problem? {
        var clipped = 0
        var dark = 0
        var count = 0
        var detailed = 0
        for (row in 0..7) for (col in 0..5) {
            var sharp = 0
            var glare = 0
            for (y in row * 220 + 10 until row * 220 + 210 step 4) {
                for (x in col * 210 + 5 until col * 210 + 205 step 4) {
                    val v = gray(x, y)
                    if (v >= 250) { clipped++; glare++ }
                    if (v < 20) dark++
                    if (maxOf(abs(v - gray(x + 2, y)), abs(v - gray(x, y + 2))) >= 34) sharp++
                    count++
                }
            }
            if (glare > 1800) return Problem.GLARE
            if (sharp >= 15) detailed++
        }
        return when {
            clipped > count / 10 -> Problem.GLARE
            dark > count * .55 -> Problem.DARK
            detailed < 15 -> Problem.BLUR
            else -> null
        }
    }

    /** Correlation of coarse luminance blocks tolerates exposure differences but rejects another face. */
    fun signature(): DoubleArray = DoubleArray(18 * 22) { i ->
        val x0 = (i % 18) * 70
        val y0 = (i / 18) * 80
        var total = 0
        for (y in y0 + 5 until y0 + 80 step 10) for (x in x0 + 5 until x0 + 70 step 10) total += gray(x, y)
        total / 56.0
    }

    private fun border(edge: Edge): Int? {
        val votes = IntArray(145)
        // Follow the first sustained colour transition from the plain rim inwards.
        for (n in 10 until 90) {
            fun sample(d: Int): Int = when (edge) {
                Edge.LEFT -> get(d, H * n / 100)
                Edge.RIGHT -> get(W - 1 - d, H * n / 100)
                Edge.TOP -> get(W * n / 100, d)
                Edge.BOTTOM -> get(W * n / 100, H - 1 - d)
            }
            val reference = sample(10)
            for (d in 16..138) {
                if (contrast(reference, sample(d + 3)) < 22 || contrast(reference, sample(d + 5)) < 18) continue
                if (contrast(sample(d - 3), sample(d + 3)) < 17) continue
                val peak = (d - 2..d + 4).maxBy { contrast(sample(it - 1), sample(it + 1)) }
                for (k in peak - 2..peak + 2) votes[k]++
                break
            }
        }
        val mode = votes.indices.maxBy { votes[it] }
        if (votes[mode] < 44) return null
        return (mode - 3..mode + 3).filter { it in votes.indices && votes[it] >= votes[mode] * .9 }
            .average().roundToInt()
    }

    fun borders(): Borders? {
        return Borders(
            border(Edge.LEFT) ?: return null, border(Edge.RIGHT) ?: return null,
            border(Edge.TOP) ?: return null, border(Edge.BOTTOM) ?: return null,
        )
    }
}

internal enum class Problem { CAMERA, OUTLINE, RESOLUTION, GLARE, DARK, BLUR, DIFFERENT, TURN, LIGHT, PROCESSING }

internal fun compareShots(a: DoubleArray, b: DoubleArray): Problem? {
    val ma = a.average()
    val mb = b.average()
    var aa = 0.0
    var bb = 0.0
    var ab = 0.0
    var difference = 0.0
    for (i in a.indices) {
        val x = a[i] - ma
        val y = b[i] - mb
        aa += x * x
        bb += y * y
        ab += x * y
        difference += abs(x - y)
    }
    if (aa * bb < 1 || ab / sqrt(aa * bb) < .78) return Problem.DIFFERENT
    if (difference / a.size < 2.5) return Problem.LIGHT
    return null
}

/** Require agreement across illuminations. With no plausible frame the user must place the guides. */
internal fun consensus(readings: List<Borders?>): Borders? {
    val frames = readings.filterNotNull()
    if (frames.size < 2) return null
    fun estimate(edge: Edge): Int? {
        val values = frames.map { it[edge] }.sorted()
        if (values.last() - values.first() > 5) return null
        return values.average().roundToInt()
    }
    return Borders(
        estimate(Edge.LEFT) ?: return null, estimate(Edge.RIGHT) ?: return null,
        estimate(Edge.TOP) ?: return null, estimate(Edge.BOTTOM) ?: return null,
    )
}
