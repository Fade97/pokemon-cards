// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.model.Printings
import org.json.JSONArray
import org.json.JSONObject
import org.opencv.core.Core
import org.opencv.core.CvType
import org.opencv.core.Mat
import org.opencv.core.Scalar
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln1p
import kotlin.math.round

/** Same clipped-pixel mask and 12 × 7 area pooling as ml/train_finish_all.py. */
internal fun localTiles(lab: Mat, top: Int, bottom: Int): List<RegionColor?> {
    val patch = lab.submat(top, bottom, 62, 442)
    val mask = Mat()
    val values = Mat()
    val grid = Mat()
    val area = Mat()
    try {
        Core.inRange(patch, Scalar(248.0, 0.0, 0.0), Scalar.all(255.0), mask)
        patch.convertTo(values, CvType.CV_32F)
        values.setTo(Scalar.all(0.0), mask)
        mask.convertTo(mask, CvType.CV_32F, -1.0 / 255, 1.0)
        val size = Size(12.0, 7.0)
        Imgproc.resize(values, grid, size, 0.0, 0.0, Imgproc.INTER_AREA)
        Imgproc.resize(mask, area, size, 0.0, 0.0, Imgproc.INTER_AREA)
        val colors = FloatArray(84 * 3)
        val weights = FloatArray(84)
        grid.get(0, 0, colors)
        area.get(0, 0, weights)
        return List(84) { i ->
            val w = weights[i]
            if (w < .5f) null else RegionColor(
                (colors[3 * i] / w).toDouble(), (colors[3 * i + 1] / w).toDouble(), (colors[3 * i + 2] / w).toDouble(),
            )
        }
    } finally {
        area.release()
        grid.release()
        values.release()
        mask.release()
        patch.release()
    }
}

/** Two 8 px bands on each edge, each split into 32 px segments. Skip rounded corners. */
internal fun rimTiles(pixels: ByteArray): List<RegionColor?> = buildList(128) {
    fun strip(x: Int, y: Int, horizontal: Boolean, segments: Int) {
        val along = if (horizontal) 3 else 504 * 3
        val across = if (horizontal) 504 * 3 else 3
        repeat(segments) { segment ->
            var l = 0
            var a = 0
            var b = 0
            var n = 0
            repeat(8) { row ->
                var i = (504 * y + x) * 3 + segment * 32 * along + row * across
                repeat(32) {
                    val light = pixels[i].toInt() and 255
                    if (light < 248) {
                        l += light
                        a += pixels[i + 1].toInt() and 255
                        b += pixels[i + 2].toInt() and 255
                        n++
                    }
                    i += along
                }
            }
            add(if (n < 128) null else RegionColor(l.toDouble() / n, a.toDouble() / n, b.toDouble() / n))
        }
    }
    for (offset in listOf(0, 8)) {
        strip(44, 4 + offset, true, 13)
        strip(44, 684 + offset, true, 13)
        strip(4 + offset, 48, false, 19)
        strip(484 + offset, 48, false, 19)
    }
}

private fun DoubleArray.percentile(fraction: Double): Double {
    val p = lastIndex * fraction
    val i = p.toInt()
    return this[i] + (this[minOf(i + 1, lastIndex)] - this[i]) * (p - i)
}

private fun motion(track: List<List<RegionColor?>>, rim: Boolean): List<Double> {
    val valid = track.first().indices.filter { i -> track.all { it[i] != null } }
    if (valid.isEmpty()) {
        require(rim) { "No continuously visible tiles" }
        return List(6) { 0.0 }
    }
    val centered = track.map { frame ->
        val tiles = valid.map { frame[it]!! }
        fun median(value: (RegionColor) -> Double) =
            DoubleArray(tiles.size) { value(tiles[it]) }.apply { sort() }.percentile(.5)
        val l = median { it.l }
        val a = median { it.a }
        val b = median { it.b }
        tiles.map { RegionColor(it.l - l, it.a - a, it.b - b) }
    }
    val channels = List(if (rim) 3 else 2) { DoubleArray(valid.size) }
    for (i in valid.indices) {
        val tile = centered.map { it[i] }
        fun span(value: (RegionColor) -> Double) = tile.maxOf(value) - tile.minOf(value)
        channels[0][i] = span { it.l }
        channels[1][i] = hypot(span { it.a }, span { it.b })
        if (rim) {
            // Discount a single color fading to gray, which can also happen under white glare.
            val radius = DoubleArray(tile.size) { hypot(tile[it].a, tile[it].b) }
            for (j in tile.indices) for (k in 0 until j) {
                val distance = hypot(tile[j].a - tile[k].a, tile[j].b - tile[k].b)
                channels[2][i] = maxOf(channels[2][i], distance - abs(radius[j] - radius[k]))
            }
        }
    }
    return channels.flatMap {
        it.sort()
        listOf(it.percentile(.5), it.percentile(.9))
    }.map { round(ln1p(it) * 1e6) / 1e6 }
}

internal fun rimFeatures(frames: List<FinishFrame>): List<Double> =
    finishFeatures(frames) + motion(frames.map { it.artTiles }, false) +
        motion(frames.map { it.bodyTiles }, false) + motion(frames.map { it.rim }, true)

/** Three-way Lab experiment. Catalog singletons can be wrong, especially in the anniversary set. */
internal class RimFinishModel(json: JSONObject) : FinishClassifier {
    private val classes = listOf(Finish.NORMAL, Finish.HOLO, Finish.REVERSE_HOLO)
    private val minimum = json.getInt("min_visible")
    private val bias = json.getJSONArray("intercept").numbers(3)
    private val weights = json.getJSONArray("coef").let { matrix ->
        require(matrix.length() == 3)
        List(3) { matrix.getJSONArray(it).numbers(18) }
    }

    init {
        require(json.getString("format") == "finish-three-way-v1" && minimum in 2..BurstRecorder.DEFAULT_FRAMES)
        require(json.getJSONArray("classes").strings() == listOf("normal", "holo", "reverse"))
        val names = mutableListOf("log_relative_l_range", "log_body_l_range", "log_art_l_range", "log_relative_ab_range")
        for (region in listOf("art", "body", "rim")) {
            val channels = if (region == "rim") listOf("l", "ab", "hue") else listOf("l", "ab")
            for (channel in channels) for (p in listOf(50, 90)) names.add("log_${region}_${channel}_motion_p$p")
        }
        require(json.getJSONArray("features").strings() == names)
    }

    private fun JSONArray.strings() = List(length()) { getString(it) }
    private fun JSONArray.numbers(size: Int): DoubleArray {
        require(length() == size)
        return DoubleArray(size) { getDouble(it).also { x -> require(x.isFinite()) } }
    }

    internal fun scores(x: List<Double>): List<Double> {
        require(x.size == 18 && x.all { it.isFinite() })
        val logits = weights.mapIndexed { i, w -> bias[i] + w.indices.sumOf { w[it] * x[it] } }
        val max = logits.max()
        val values = logits.map { exp(it - max) }
        val sum = values.sum()
        return values.map { it / sum }
    }

    override fun predict(printings: Printings?, frames: List<FinishFrame?>): FinishPrediction {
        if (frames.size < BurstRecorder.DEFAULT_FRAMES) return FinishPrediction.Sampling(frames.size)
        val visible = frames.filterNotNull()
        if (visible.size < minimum) return FinishPrediction.Glare
        val features = rimFeatures(visible)
        if (features.all { it < ln1p(3.0) - 1e-6 }) return FinishPrediction.TooStill
        val scores = scores(features)
        val winner = scores.indices.maxBy { scores[it] }
        return FinishPrediction.Rim(classes[winner], scores[winner])
    }
}
