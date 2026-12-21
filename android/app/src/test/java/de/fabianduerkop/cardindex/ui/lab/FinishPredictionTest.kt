// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import androidx.test.ext.junit.runners.AndroidJUnit4
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.model.Printings
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FinishPredictionTest {
    private val source = """{
        "format":1, "low":0.35, "high":0.65, "min_frames":5,
        "features":["log_relative_l_range","log_body_l_range","log_art_l_range","log_relative_ab_range"],
        "models":{
          "normal":{"intercept":-2,"coef":[1,0,0,0]},
          "holo":{"intercept":2,"coef":[-1,0,0,0]}
        }
    }"""
    private val model = FinishModel(JSONObject(source))
    private val normal = Printings.parse("normal,reverse")
    private val holo = Printings.parse("holo,reverse")
    private fun frame(delta: Int) = FinishFrame(RegionColor(20.0, 130.0, 102.0), RegionColor(70.0 + delta, 110.0, 100.0))

    @Test fun exactCatalogPairsChooseClassifierAndUnsureIsPreserved() {
        fun verdict(pair: Printings?, delta: Int) = (model.predict(pair,
            List(8) { frame(if (it == 0) delta else 0) }) as FinishPrediction.Estimate).finish
        assertEquals(Finish.REVERSE_HOLO, verdict(normal, 24))
        assertEquals(Finish.HOLO, verdict(holo, 24))
        assertEquals(null, verdict(normal, 6))
        assertEquals(null, verdict(holo, 6))
        assertEquals(FinishPrediction.TooStill, model.predict(normal, List(8) { frame(0) }))
        val window = FinishWindow(model)
        assertEquals(FinishPrediction.Catalog(Finish.HOLO),
            window.observe("single", Printings.parse("holo"), 0) { error("catalog does not sample") })
        for (pair in listOf(null, "normal,holo,reverse", "normal,holo")) {
            assertEquals(FinishPrediction.Unsupported,
                window.observe("card-$pair", Printings.parse(pair), 0) { error("no comparison") })
        }
    }

    @Test fun relativeColorAndLuminanceFollowPythonFeatureOrder() {
        val moved = FinishFrame(RegionColor(28.0, 134.0, 102.0), RegionColor(90.0, 111.0, 104.0))
        assertEquals(listOf(2.564949, 3.044522, 2.197225, 1.791759), finishFeatures(listOf(frame(0), moved)))
        assertThrows(IllegalArgumentException::class.java) { FinishModel(JSONObject(source).put("format", 2)) }
    }

    @Test fun freshnessCadenceAndGlare() {
        val window = FinishWindow(model)
        assertEquals(FinishPrediction.Sampling(1), window.observe("a", normal, 0) { frame(0) })
        assertEquals(FinishPrediction.Sampling(1), window.observe("a", normal, 199) { error("too soon") })
        assertEquals(FinishPrediction.Sampling(2), window.observe("a", normal, 200) { frame(5) })
        assertEquals(FinishPrediction.Sampling(1), window.observe("b", normal, 400) { frame(6) })
        assertEquals(FinishPrediction.Sampling(1), window.observe("b", normal, 3000) { frame(0) })
        repeat(4) { window.observe("b", normal, 3200L + it * 200) { null } }
        repeat(2) { window.observe("b", normal, 4000L + it * 200) { frame(24) } }
        assertEquals(FinishPrediction.Glare, window.observe("b", normal, 4400) { frame(4) })
        window.observe("b", normal, 4600) { frame(4) }
        val recovered = window.observe("b", normal, 4800) { frame(0) } as FinishPrediction.Estimate
        assertEquals(Finish.REVERSE_HOLO, recovered.finish)
        window.clear()
        val recorded = List(8) { i -> window.observe("b", holo, 7000L + i * 2000, recorded = true) { frame(i * 4) } }
        assertEquals(Finish.HOLO, (recorded.last() as FinishPrediction.Estimate).finish)
    }
}
