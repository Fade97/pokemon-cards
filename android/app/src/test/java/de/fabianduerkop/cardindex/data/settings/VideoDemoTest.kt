// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.data.settings

import android.content.Context
import androidx.core.content.edit
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import de.fabianduerkop.cardindex.BuildConfig
import de.fabianduerkop.cardindex.data.pro.DebugEntitlements
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class VideoDemoTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun onlyDevelopCanRecordAndItsProSwitchIsRestoredAfterwards() = runBlocking {
        val settings = AppSettings(context)
        val pro = DebugEntitlements(settings, null).isPro
        val develop = BuildConfig.BUILD_TYPE == "develop"
        assertFalse(settings.videoDemo)
        settings.debugPro = true
        assertTrue(pro.first())

        settings.videoDemo = true
        assertEquals(develop, AppSettings(context).videoDemoFlow.first())
        assertEquals(!develop, pro.first())

        settings.videoDemo = false
        assertFalse(AppSettings(context).videoDemo)
        assertTrue(pro.first())
    }

    @Test
    fun restoredFlagCannotActivateOtherBuildsAndDoesNotGrantPro() {
        context.getSharedPreferences("settings", Context.MODE_PRIVATE).edit { putBoolean("video_demo", true) }
        val settings = AppSettings(context)
        assertEquals(BuildConfig.BUILD_TYPE == "develop", settings.videoDemo)
        assertFalse(settings.debugPro)
        settings.videoDemo = false
        assertFalse(settings.debugPro)
    }
}
