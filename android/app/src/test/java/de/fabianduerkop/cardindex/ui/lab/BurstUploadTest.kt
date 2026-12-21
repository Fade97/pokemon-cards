// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class BurstUploadTest {
    @get:Rule val temp = TemporaryFolder()

    @Test
    fun pythonAndAndroidUseIdenticalBytes() {
        val folder = temp.newFolder()
        val names = listOf("burst.json") + (0 until 8).flatMap { listOf("frame-0$it.jpg", "crop-0$it.jpg") }
        names.forEachIndexed { index, name -> File(folder, name).writeText(index.toString()) }
        File(folder, "extra").writeText("never upload this")
        assertEquals("1b54663a755bcbbd8de59aa131ec107d0991db23535963dc6a1080d31dabc2a5",
            BurstUpload.hash(BurstUpload.encode(folder)))
        File(folder, "crop-07.jpg").delete()
        assertThrows(IllegalArgumentException::class.java) { BurstUpload.encode(folder) }
    }

    @Test
    fun noAccessOnUnpairedDevicesAndNoPathTraversal() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        assertFalse(BurstUpload.enabled(context))
        assertNull(BurstUpload.credential(context))
        assertNull(BurstUpload.folder(context, "../files"))
        BurstUpload.setEnabled(context, true)
        assertFalse(BurstUpload.enabled(context))
    }
}
