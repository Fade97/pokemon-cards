// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LabCameraControllerTest {
    @Test fun onlyTiltBurstsIgnoreSensorRotation() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        assertFalse(labCameraController(context, tilt = true).isAutoRotationEnabled)
        assertTrue(labCameraController(context, tilt = false).isAutoRotationEnabled)
    }
}
