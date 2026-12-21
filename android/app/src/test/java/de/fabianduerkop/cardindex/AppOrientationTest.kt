// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex

import android.content.pm.ActivityInfo
import org.junit.Assert.assertEquals
import org.junit.Test

class AppOrientationTest {
    @Test fun phonesStayInPortrait() {
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT, appOrientation(384))
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT, appOrientation(599))
    }

    @Test fun tabletsFollowSystemRotation() {
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED, appOrientation(600))
        assertEquals(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED, appOrientation(840))
    }
}
