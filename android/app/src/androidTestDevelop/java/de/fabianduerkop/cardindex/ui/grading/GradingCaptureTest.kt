// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import de.fabianduerkop.cardindex.recognition.Pt
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class GradingCaptureTest {
    private val corners = listOf(Pt(100.0, 100.0), Pt(800.0, 100.0), Pt(800.0, 1080.0), Pt(100.0, 1080.0))

    @Test fun manualRecoveryDoesNotBypassQualityOrInventPadding() {
        val frame = Bitmap.createBitmap(900, 1180, Bitmap.Config.ARGB_8888)
        frame.eraseColor(0xff777777.toInt())
        assertTrue(capture(frame, 0) is OutlineCheck)
        fun rejection(points: List<Pt>) = assertThrows(Unusable::class.java) { rectifyShot(frame, points) }.reason
        assertEquals(Problem.BLUR, rejection(corners))
        assertEquals(Problem.MARGIN, rejection(corners.map { it - Pt(95.0, 0.0) }))
        assertEquals(Problem.RESOLUTION, rejection(corners.map { it * .5 }))
        assertEquals(Problem.PERSPECTIVE, rejection(corners.reversed()))
    }

    /** Optional local regression fixture, never bundled. Place an upright foil photo in app-private files. */
    @Test fun realFoilPhotoAndSensorRotation() {
        val file = File(InstrumentationRegistry.getInstrumentation().targetContext.filesDir, "grading-test.jpg")
        assumeTrue(file.isFile)
        val photo = checkNotNull(BitmapFactory.decodeFile(file.path))
        val sensor = Bitmap.createBitmap(photo, 0, 0, photo.width, photo.height, Matrix().apply { setRotate(-90f) }, false)
        val a = capture(photo, 0)
        val b = capture(sensor, 90)
        assertTrue("Portrait rejected: $a", a is Shot)
        assertTrue("Sensor rejected: $b", b is Shot)
        assertEquals(PHOTO_W, (a as Shot).image.width)
        assertEquals(PHOTO_H, (b as Shot).image.height)
        assertNotEquals(Problem.DIFFERENT, compareShots(a.signature, b.signature))

        // When metadata describes a second rotation, keep the same shot for confirmation.
        val pending = capture(photo, 90) as OutlineCheck
        assertEquals(Problem.ROTATION, pending.reason)
        val confirmed = rectifyShot(pending.source, pending.corners)
        assertNotEquals(Problem.DIFFERENT, compareShots(a.signature, confirmed.signature))
        assertEquals(a.limitedDetail, confirmed.limitedDetail)
    }
}
