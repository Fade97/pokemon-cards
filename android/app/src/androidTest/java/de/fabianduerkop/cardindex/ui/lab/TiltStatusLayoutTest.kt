// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import de.fabianduerkop.cardindex.MainActivity
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.model.Finish
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class TiltStatusLayoutTest {
    @Test fun previewKeepsItsHeightWhenTheFrameTurnsGreen() {
        val scales = listOf(Density(4f, .9f), Density(1.875f), Density(2.625f), Density(3.5f), Density(2.625f, 1.4f))
        val states = listOf(null, FinishPrediction.Sampling(3), FinishPrediction.Estimate(Finish.REVERSE_HOLO, .81),
            FinishPrediction.Rim(Finish.REVERSE_HOLO, .96), FinishPrediction.Glare, FinishPrediction.Catalog(Finish.HOLO), null, null)
        val heights = Array(scales.size) { IntArray(states.size) }
        val measured = CountDownLatch(scales.size * states.size)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.onActivity { activity ->
                activity.setContent {
                    LumifoilTheme {
                        // Measure each state in the same viewport as its peers. A one-pixel difference
                        // in the space left above the dock can reconfigure CameraX.
                        Box(Modifier.fillMaxSize()) {
                            scales.forEachIndexed { i, density ->
                                CompositionLocalProvider(LocalDensity provides density) {
                                    states.forEachIndexed { j, prediction ->
                                        Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
                                            Box(Modifier.weight(1f).fillMaxWidth().onSizeChanged {
                                                if (heights[i][j] == 0) {
                                                    heights[i][j] = it.height
                                                    measured.countDown()
                                                }
                                            })
                                            val recording = j == states.lastIndex - 1
                                            val hint = when {
                                                recording -> stringResource(R.string.tilt_progress, 4, 8)
                                                prediction != null -> stringResource(R.string.tilt_card, "Test", "de/me04-001")
                                                else -> stringResource(R.string.tilt_hold)
                                            }
                                            val caption = when {
                                                j == states.lastIndex -> stringResource(R.string.tilt_saved_count, 1)
                                                prediction != null -> stringResource(R.string.tilt_preview_hint)
                                                else -> ""
                                            }
                                            TiltStatusContent(hint, prediction, caption, if (recording) .5f else null)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            assertTrue("Layout was never measured", measured.await(30, TimeUnit.SECONDS))
            heights.forEachIndexed { i, row ->
                assertTrue(row.first() > 0)
                assertEquals("${scales[i]}: ${row.toList()}", 1, row.distinct().size)
            }
        }
    }
}
