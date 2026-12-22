// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.IOException

@RunWith(AndroidJUnit4::class)
class CenteringTest {
    private val context get() = ApplicationProvider.getApplicationContext<Context>()
    private val sample = CenteringProfile(2, 30, 1.0, 1.15)

    @Test fun gradeAndDisplayUseTheSameScaleAndUploadsKeepTheRawPixels() {
        val raw = Borders(55, 45, 46, 54)
        val adjusted = checkNotNull(sample.applyTo(raw, isFront = false))
        assertEquals(raw, sample.applyTo(raw, isFront = true))
        assertEquals(55.75, adjusted.leftPercent, .0001)
        assertEquals(45.4, adjusted.topPercent, .0001)
        val front = Review(raw, emptyList(), reviewed = true)
        val back = front.copy(borders = adjusted)
        assertEquals(8..10, grade(front, front))
        assertEquals(7..9, grade(front, back))
        assertEquals("[55,45,46,54]", back.record().getJSONArray("borders").toString())
        assertNull(sample.applyTo(null, isFront = false))
        val moved = adjusted.adjusted(Edge.LEFT, 54)
        assertEquals(100.0 * 54 / 99, moved.leftPercent, .0001)
        assertEquals(adjusted.topPercent, moved.topPercent, .0001)
        assertEquals(8..10, grade(front, back.copy(borders = moved)))
    }

    @Test fun bundledProfileAndNewerCacheSurviveOfflineOrUntrustedResponses() {
        val store = CenteringStore(context)
        val base = store.local()
        assertTrue(base.cards >= 5)
        val revision = base.revision + 1
        val doc = """{"format":1,"cards":45,"revision":$revision,"front":1.1,"back":1.2}"""
        fun load(body: String?, status: Int = 200) = store.refresh(OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            assertEquals("GET", request.method)
            assertEquals("https://bursts.foilark.app/v1/android-centering", request.url.toString())
            assertNull(request.header("Authorization"))
            assertNull(request.body)
            if (body == null) throw IOException("offline")
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status)
                .message("test").body(body.toResponseBody()).build()
        }.build())
        val newer = CenteringProfile(revision, 45, 1.1, 1.2)
        assertNull(load(null))
        assertEquals(base, store.local())
        assertNull(load(doc, 500))
        assertNull(load(doc + " ".repeat(1100)))
        assertNull(load(doc.replace("1.2", "10.0")))
        assertNull(load(doc.replace("\"format\":1", "\"format\":2")))
        assertEquals(newer, load(doc))
        assertNull(load(doc.replace("1.2", "1.3")))
        assertNull(load(doc.replace("$revision", "1")))
        assertNull(load(null))
        assertEquals(newer, CenteringStore(context).local())
    }
}
