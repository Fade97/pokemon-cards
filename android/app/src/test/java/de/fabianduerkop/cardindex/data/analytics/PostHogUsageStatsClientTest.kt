// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.data.analytics

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.posthog.android.PostHogAndroid
import java.util.concurrent.TimeUnit
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PostHogUsageStatsClientTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun onlyFilteredAnalyticsReachTheServer() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody("""{"results":{}}"""))
            val config = PostHogUsageStatsClient(context, "phc_test", server.url("/").toString()).config()
            config.captureApplicationLifecycleEvents = false // A single, deterministic event for this test.
            config.flushAt = 1
            val sdk = PostHogAndroid.with(context, config)
            try {
                sdk.capture("card_added", properties = mapOf("language" to "de", "\$device_name" to "private"))
                val request = checkNotNull(server.takeRequest(10, TimeUnit.SECONDS))
                assertEquals("POST", request.method)
                assertEquals("/i/v1/analytics/events", request.path)
                val event = JSONObject(request.body.readUtf8()).getJSONArray("batch").getJSONObject(0)
                assertEquals("card_added", event.getString("event"))
                assertFalse(event.getJSONObject("options").getBoolean("process_person_profile"))
                val props = event.getJSONObject("properties")
                assertEquals("de", props.getString("language"))
                PostHogUsageStatsClient.DROPPED_PROPERTIES.forEach { assertFalse(it, props.has(it)) }
            } finally {
                sdk.close()
            }
            assertEquals(1, server.requestCount)
        }
    }

    @Test
    fun remoteConfigurationAndFlagRequestsStayLocal() {
        MockWebServer().use { server ->
            val config = PostHogUsageStatsClient(context, "phc_test", server.url("/").toString()).config()
            val client = checkNotNull(config.httpClient)
            val remote = Request.Builder().url(server.url("/array/phc_test/config")).build()
            val flags = Request.Builder().url(server.url("/flags/?v=2")).post("{}".toRequestBody()).build()
            client.newCall(remote).execute().use { assertEquals("{}", it.body.string()) }
            client.newCall(flags).execute().use { assertEquals(403, it.code) }
            assertEquals(0, server.requestCount)
        }
    }
}
