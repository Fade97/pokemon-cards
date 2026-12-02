// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.data.analytics

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UsageStatsTest {
    private class FakeClient : UsageStatsClient {
        var starts = 0
        var erased = 0
        val sent = mutableListOf<Pair<String, Map<String, Any>>>()

        override fun start() { starts++ }

        override fun capture(event: String, properties: Map<String, Any>) { sent += event to properties }

        override fun stopAndErase() { erased++ }
    }

    private var consent: String? = null
    private val client = FakeClient()
    private val stats = UsageStats({ consent }, client)

    @Test
    fun `without consent the SDK is never set up and nothing is sent`() {
        stats.startIfEnabled()
        stats.capture(UsageEvent.COLLECTION_CREATED)
        assertEquals(0, client.starts)
        assertTrue(client.sent.isEmpty())
    }

    @Test
    fun `an older consent text counts as off`() {
        consent = "stats-0"
        stats.startIfEnabled()
        assertFalse(stats.enabled)
        assertEquals(0, client.starts)
    }

    @Test
    fun `with consent the SDK starts once and events are sent`() {
        consent = UsageStatsConsent.VERSION
        stats.startIfEnabled()
        stats.startIfEnabled()
        stats.capture(UsageEvent.CARD_ADDED, mapOf(PROP_LANGUAGE to "de"))
        assertEquals(1, client.starts)
        assertEquals(listOf("card_added" to mapOf<String, Any>(PROP_LANGUAGE to "de")), client.sent)
    }

    @Test
    fun `withdrawing stops sending at once and erases the SDK's data`() {
        consent = UsageStatsConsent.VERSION
        stats.startIfEnabled()
        consent = null
        stats.capture(UsageEvent.COLLECTION_CREATED)
        stats.stop()
        stats.capture(UsageEvent.COLLECTION_CREATED)
        assertTrue(client.sent.isEmpty())
        assertEquals(1, client.erased)
    }

    @Test
    fun `turning it on again after withdrawing sets the SDK up again`() {
        consent = UsageStatsConsent.VERSION
        stats.startIfEnabled()
        consent = null
        stats.stop()
        consent = UsageStatsConsent.VERSION
        stats.startIfEnabled()
        assertEquals(2, client.starts)
    }

    @Test
    fun `only allowed properties with valid values are sent`() {
        val props = UsageStats.allowedProperties(
            UsageEvent.LANGUAGE_ADDED,
            mapOf(PROP_LANGUAGE to "zh-tw", "cardId" to "sv1-25", "name" to "Pikachu"),
        )
        assertEquals(mapOf<String, Any>(PROP_LANGUAGE to "zh-tw"), props)
        assertTrue(UsageStats.allowedProperties(UsageEvent.LANGUAGE_ADDED, mapOf(PROP_LANGUAGE to "sv1-25 Pikachu")).isEmpty())
        assertTrue(UsageStats.allowedProperties(UsageEvent.COLLECTION_CREATED, mapOf(PROP_LANGUAGE to "en")).isEmpty())
    }

    @Test
    fun `a build without a project token has no switch and sends nothing`() {
        consent = UsageStatsConsent.VERSION
        val none = UsageStats({ consent }, client = null)
        none.startIfEnabled()
        none.capture(UsageEvent.COLLECTION_CREATED)
        none.stop()
        assertFalse(none.available)
        assertFalse(none.enabled)
    }

    @Test
    fun `identifying device properties are stripped, the model and Android version stay`() {
        val props = mutableMapOf<String, Any>(
            "\$device_model" to "SM-S938B",
            "\$os_version" to "16",
            "\$device_name" to "pa3q",
            "\$network_carrier" to "Telekom",
            "\$timezone" to "Europe/Berlin",
            "\$screen_width" to 412,
            "\$process_person_profile" to false,
        )
        val out = PostHogUsageStatsClient.stripDeviceProperties(props)
        assertEquals(setOf("\$device_model", "\$os_version", "\$process_person_profile"), out.keys)
    }
}
