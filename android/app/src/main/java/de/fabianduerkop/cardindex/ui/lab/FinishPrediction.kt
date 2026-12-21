// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.graphics.Bitmap
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.model.Printing
import de.fabianduerkop.cardindex.model.Printings
import org.json.JSONObject
import org.opencv.android.Utils
import org.opencv.core.Mat
import org.opencv.imgcodecs.Imgcodecs
import org.opencv.imgproc.Imgproc
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln1p
import kotlin.math.round

/** Lab display only. Never feed an estimate back into the collector's labels. */
sealed interface FinishPrediction {
    data class Sampling(val frames: Int) : FinishPrediction
    data class Catalog(val finish: Finish) : FinishPrediction
    data class Rim(val finish: Finish, val score: Double) : FinishPrediction
    data class Estimate(val finish: Finish?, val reverseScore: Double) : FinishPrediction
    data object TooStill : FinishPrediction
    data object Glare : FinishPrediction
    data object Unsupported : FinishPrediction
}

/** Median OpenCV Lab channels in the two regions of an upright 504 × 704 crop. */
internal data class RegionColor(val l: Double, val a: Double, val b: Double)

internal data class FinishFrame(
    val art: RegionColor,
    val body: RegionColor,
    val artTiles: List<RegionColor?> = emptyList(),
    val bodyTiles: List<RegionColor?> = emptyList(),
    val rim: List<RegionColor?> = emptyList(),
)

/** Same masks and even-sample medians as ml/finish_features.py. Reuse the scratch buffer on the Lab worker. */
internal class FinishSampler(private val rim: Boolean = false) {
    private val pixels = ByteArray(504 * 704 * 3)

    fun measure(crop: Bitmap): FinishFrame? {
        require(crop.width == 504 && crop.height == 704)
        val rgba = Mat()
        try {
            Utils.bitmapToMat(crop, rgba)
            return measure(rgba, Imgproc.COLOR_RGB2Lab)
        } finally {
            rgba.release()
        }
    }

    fun measureSaved(path: String): FinishFrame? {
        val bgr = Imgcodecs.imread(path)
        try {
            require(bgr.cols() == 504 && bgr.rows() == 704)
            return measure(bgr, Imgproc.COLOR_BGR2Lab)
        } finally {
            bgr.release()
        }
    }

    private fun measure(source: Mat, conversion: Int): FinishFrame? {
        val lab = Mat()
        try {
            Imgproc.cvtColor(source, lab, conversion)
            lab.get(0, 0, pixels)
            val art = region(100, 312) ?: return null
            val body = region(361, 570) ?: return null
            if (!rim) return FinishFrame(art, body)
            return FinishFrame(art, body, localTiles(lab, 100, 312), localTiles(lab, 361, 570), rimTiles(pixels))
        } finally {
            lab.release()
        }
    }

    private fun region(top: Int, bottom: Int): RegionColor? {
        val l = IntArray(256)
        val a = IntArray(256)
        val b = IntArray(256)
        var count = 0
        for (y in top until bottom) {
            var i = (504 * y + 62) * 3
            repeat(380) {
                val light = pixels[i].toInt() and 255
                if (light < 248) {
                    l[light]++
                    a[pixels[i + 1].toInt() and 255]++
                    b[pixels[i + 2].toInt() and 255]++
                    count++
                }
                i += 3
            }
        }
        if (count * 2 < 380 * (bottom - top)) return null
        fun median(histogram: IntArray): Double {
            var seen = 0
            var lower = -1
            for (value in histogram.indices) {
                seen += histogram[value]
                if (lower == -1 && seen > (count - 1) / 2) lower = value
                if (seen > count / 2) return (lower + value) / 2.0
            }
            error("Incomplete histogram")
        }
        return RegionColor(median(l), median(a), median(b))
    }
}

internal fun finishFeatures(frames: List<FinishFrame>): List<Double> {
    fun span(value: (FinishFrame) -> Double) = frames.maxOf(value) - frames.minOf(value)
    return listOf(
        span { it.body.l - it.art.l }, span { it.body.l }, span { it.art.l },
        hypot(span { it.body.a - it.art.a }, span { it.body.b - it.art.b }),
    ).map { round(ln1p(it) * 1e6) / 1e6 }
}

internal interface FinishClassifier {
    fun predict(printings: Printings?, frames: List<FinishFrame?>): FinishPrediction
}

internal fun loadFinishModel(json: JSONObject): FinishClassifier =
    if (json.optString("format") == "finish-three-way-v1") RimFinishModel(json) else FinishModel(json)

/** Format 1 from ml/train_finish.py. Scores are model outputs, not calibrated probabilities. */
internal class FinishModel(json: JSONObject) : FinishClassifier {
    private val low = json.getDouble("low")
    private val high = json.getDouble("high")
    private val minimum = json.getInt("min_frames")
    private val classifiers = listOf(Printing.NORMAL, Printing.HOLO).associateWith { base ->
        val model = json.getJSONObject("models").optJSONObject(base.key) ?: return@associateWith null
        val weights = model.getJSONArray("coef")
        require(weights.length() == 4)
        val coef = List(4) { weights.getDouble(it) }
        val intercept = model.getDouble("intercept")
        require(intercept.isFinite() && coef.all { it.isFinite() })
        intercept to coef
    }

    init {
        val schema = json.getJSONArray("features")
        require(json.getInt("format") == 1 && minimum in 1..BurstRecorder.DEFAULT_FRAMES)
        require(low in 0.0..0.5 && high in 0.5..1.0 && low < high)
        require(List(schema.length()) { schema.getString(it) } == listOf(
            "log_relative_l_range", "log_body_l_range", "log_art_l_range", "log_relative_ab_range",
        ))
    }

    /** Return a catalog result immediately, or wait for a full tilt before estimating the finish. */
    override fun predict(printings: Printings?, frames: List<FinishFrame?>): FinishPrediction {
        printings?.onlyFinish?.let { return FinishPrediction.Catalog(it) }
        val base = when (printings?.values) {
            setOf(Printing.NORMAL, Printing.REVERSE) -> Printing.NORMAL
            setOf(Printing.HOLO, Printing.REVERSE) -> Printing.HOLO
            else -> return FinishPrediction.Unsupported
        }
        val (intercept, coef) = classifiers[base] ?: return FinishPrediction.Unsupported
        if (frames.size < BurstRecorder.DEFAULT_FRAMES) return FinishPrediction.Sampling(frames.size)
        val visible = frames.filterNotNull()
        if (visible.size < minimum) return FinishPrediction.Glare
        val x = finishFeatures(visible)
        // A stationary preview otherwise gives an extreme score from the intercept alone.
        // Ask for another angle if all four raw ranges are below three Lab levels.
        if (x.all { it < ln1p(3.0) - 1e-6 }) return FinishPrediction.TooStill
        val score = 1.0 / (1.0 + exp(-(intercept + coef.indices.sumOf { coef[it] * x[it] })))
        val finish = when {
            score <= low -> base.finish
            score >= high -> Finish.REVERSE_HOLO
            else -> null
        }
        return FinishPrediction.Estimate(finish, score)
    }
}

/** Rolling preview, or exactly the eight saved crops during recording. Null samples are clipped frames. */
internal class FinishWindow(private val model: FinishClassifier) {
    val usesRim = model is RimFinishModel
    private val samples = ArrayDeque<FinishFrame?>()
    private var key: String? = null
    private var lastAt = 0L
    private var prediction: FinishPrediction? = null

    fun clear() {
        key = null
        samples.clear()
        prediction = null
    }

    fun observe(card: String, printings: Printings?, now: Long, recorded: Boolean = false, sample: () -> FinishFrame?): FinishPrediction {
        if (card != key || (!recorded && now - lastAt > 1500L)) clear()
        if (key == null) {
            key = card
            prediction = model.predict(printings, emptyList())
        }
        val current = checkNotNull(prediction)
        if (current is FinishPrediction.Catalog || current is FinishPrediction.Unsupported) return current
        if (!recorded && samples.isNotEmpty() && now - lastAt < BurstRecorder.DEFAULT_GAP_MS) return current
        if (samples.size == BurstRecorder.DEFAULT_FRAMES) samples.removeFirst()
        samples.addLast(sample())
        lastAt = now
        return model.predict(printings, samples).also { prediction = it }
    }
}
