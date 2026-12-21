// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.DataInputStream

@RunWith(AndroidJUnit4::class)
class CalibrationTest {
    @Test fun onlyCompletePairsEnterThePrivateQueueAndContainNoManualReference() {
        val ctx = ApplicationProvider.getApplicationContext<Context>()
        val shot = Shot(Bitmap.createBitmap(PHOTO_W, PHOTO_H, Bitmap.Config.ARGB_8888), doubleArrayOf())
        shot.image.setPixel(PAD, PAD, android.graphics.Color.RED)
        shot.image.setPixel(PAD + W - 1, PAD + H - 1, android.graphics.Color.BLUE)
        val frame = shot.image.frame()
        assertEquals(android.graphics.Color.RED, frame[0, 0])
        assertEquals(android.graphics.Color.BLUE, frame[W - 1, H - 1])
        val auto = Review(Borders(40, 60, 55, 45), listOf(Mark(4, 17, Defect.CORNER)))
        val face = Face(List(3) { shot }, auto, auto.copy(foil = Foil.HOLO))
        assertThrows(IllegalArgumentException::class.java) {
            saveCalibration(ctx, "card01", face, Face())
        }
        assertTrue(pending(ctx).isEmpty())
        saveCalibration(ctx, "card01", face, face)
        val file = pending(ctx).single()
        try {
            DataInputStream(file.inputStream()).use { input ->
                val manifest = JSONObject(String(ByteArray(input.readInt()).also { input.readFully(it) }))
                assertFalse(manifest.has("reference"))
                assertEquals(PAD, manifest.getInt("padding"))
                assertEquals(file.name, manifest.getString("id"))
                val front = manifest.getJSONObject("automatic").getJSONObject("front")
                assertEquals("UNKNOWN", front.getString("foil"))
                assertEquals("[40,60,55,45]", front.getJSONArray("borders").toString())
                assertEquals("CORNER", front.getJSONArray("marks").getJSONObject(0).getString("type"))
                repeat(6) {
                    val bytes = ByteArray(input.readInt()).also { input.readFully(it) }
                    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
                    assertEquals(PHOTO_W, opts.outWidth)
                    assertEquals(PHOTO_H, opts.outHeight)
                    assertEquals(255, bytes.first().toInt() and 255)
                    assertEquals(217, bytes.last().toInt() and 255)
                }
                assertEquals(-1, input.read())
            }
        } finally {
            file.delete()
            shot.image.recycle()
        }
    }
}
