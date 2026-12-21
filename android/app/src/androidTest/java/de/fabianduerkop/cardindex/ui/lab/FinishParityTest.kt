// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.model.Printings
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.opencv.android.OpenCVLoader
import java.io.File
import kotlin.math.abs

@RunWith(AndroidJUnit4::class)
class FinishParityTest {
    @Test fun liveRimOnlyMotionOverridesNeitherCatalogNorManualLabels() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        assumeTrue("finish-model.json" in context.assets.list("").orEmpty())
        val json = context.assets.open("finish-model.json").bufferedReader().use { it.readText() }
        val model = loadFinishModel(JSONObject(json))
        assumeTrue(model is RimFinishModel)
        check(OpenCVLoader.initLocal())
        val sampler = FinishSampler(rim = true)
        val crop = Bitmap.createBitmap(504, 704, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(crop)
        val paint = Paint()
        val frames = List(8) { i ->
            canvas.drawColor(Color.GRAY)
            paint.color = if (i % 2 == 0) Color.RED else Color.BLUE
            canvas.drawRect(4f, 48f, 20f, 656f, paint)
            checkNotNull(sampler.measure(crop))
        }
        crop.recycle()
        val x = rimFeatures(frames)
        assertEquals(List(12) { 0.0 }, x.take(12))
        assertTrue(x.last() > 0.0)
        val result = model.predict(null, frames)
        assertTrue(result is FinishPrediction.Rim)
        assertEquals(result, model.predict(Printings.parse("normal"), frames))
        assertEquals(FinishPrediction.TooStill, model.predict(null, List(8) { frames.first() }))
        assertEquals(FinishPrediction.Glare, model.predict(null, List(8) { null }))
    }

    @Test fun pythonLabMediansAndRanges() {
        check(OpenCVLoader.initLocal())
        val sampler = FinishSampler()
        val crop = Bitmap.createBitmap(504, 704, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(crop)
        val paint = Paint()
        val frames = List(8) { i ->
            paint.color = if (i == 0) Color.WHITE else Color.rgb(160 - i, 71 + i * 4, 36 + i)
            canvas.drawRect(0f, 100f, 504f, 312f, paint)
            paint.color = Color.rgb(56 + i * 8, 32 + i * 12, 88 - i)
            canvas.drawRect(0f, 361f, 504f, 570f, paint)
            paint.color = Color.rgb(88 + i * 9, 44 + i * 9, 74 - i)
            canvas.drawRect(62f, 361f, 252f, 570f, paint)
            sampler.measure(crop)
        }
        crop.recycle()
        assertNull(frames.first())
        // ml/finish_features.py on the same RGB rectangles, converted to BGR.
        assertEquals(listOf(3.871201, 4.094345, 2.564949, 3.600773), finishFeatures(frames.filterNotNull()))
    }

    /** Optional local replay of private PNG crops and the Python scores. Never package them with the app. */
    @Test fun privateBurstScores() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = context.getExternalFilesDir("finish-parity")
        val expected = File(dir, "expected.json")
        assumeTrue(expected.isFile)
        check(OpenCVLoader.initLocal())
        val sampler = FinishSampler()
        val modelJson = if (context.packageName.endsWith(".develop")) {
            context.assets.open("finish-model.json").bufferedReader().use { it.readText() }
        } else File(dir, "model.json").readText()
        val model = loadFinishModel(JSONObject(modelJson)) as? FinishModel ?: return
        val rows = JSONObject(expected.readText()).getJSONArray("rows")
        check(rows.length() > 0)
        repeat(rows.length()) { i ->
            val row = rows.getJSONObject(i)
            val frames = List(8) { j ->
                val bitmap = checkNotNull(BitmapFactory.decodeFile(File(dir, "$i-$j.png").path))
                try { sampler.measure(bitmap) } finally { bitmap.recycle() }
            }
            val pair = Printings.parse(row.getString("base") + ",reverse")
            val result = model.predict(pair, frames) as FinishPrediction.Estimate
            assertEquals("burst $i", row.getDouble("score"), result.reverseScore, 1e-5)
        }
    }

    /** Opt-in private replay. Only numbered JPEG crops and scores, never packaged in the APK. */
    @Test fun privateRimReplay() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.filesDir, "finish-rim")
        val expected = File(dir, "expected.json")
        assumeTrue(expected.isFile)
        check(OpenCVLoader.initLocal())
        val sampler = FinishSampler(rim = true)
        val json = context.assets.open("finish-model.json").bufferedReader().use { it.readText() }
        val model = loadFinishModel(JSONObject(json)) as RimFinishModel
        val rows = JSONArray(expected.readText())
        val window = FinishWindow(model)
        var maxScoreError = 0.0
        var maxFeatureError = 0.0
        var mismatches = 0
        val catalog = Printings.parse("normal")
        check(rows.length() > 0)
        repeat(rows.length()) { i ->
            val row = rows.getJSONObject(i)
            val frames = List(8) { j -> sampler.measureSaved(File(dir, "$i-$j.jpg").path) }
            val visible = frames.filterNotNull()
            assertEquals(row.getInt("visible"), visible.size)
            val features = rimFeatures(visible)
            val scores = model.scores(features)
            val reference = row.getJSONArray("features")
            val python = row.getJSONArray("scores")
            features.forEachIndexed { k, x -> maxFeatureError = maxOf(maxFeatureError, abs(x - reference.getDouble(k))) }
            scores.forEachIndexed { k, p -> maxScoreError = maxOf(maxScoreError, abs(p - python.getDouble(k))) }
            val estimate = frames.mapIndexed { j, sample ->
                window.observe("card-$i", catalog, j * 200L, recorded = true) { sample }
            }.last() as FinishPrediction.Rim
            assertEquals(scores.max(), estimate.score, 1e-10)
            val labels = listOf(Finish.NORMAL, Finish.HOLO, Finish.REVERSE_HOLO)
            if (estimate.finish != labels[row.getInt("verdict")]) mismatches++
        }
        android.util.Log.i("RimParity", "bursts=${rows.length()} mismatches=$mismatches features=$maxFeatureError scores=$maxScoreError")
        assertEquals(0, mismatches)
        assertEquals(0.0, maxFeatureError, .001)
        assertEquals(0.0, maxScoreError, .001)
    }
}
