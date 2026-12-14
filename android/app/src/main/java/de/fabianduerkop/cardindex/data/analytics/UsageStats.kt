// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.data.analytics

/*
 * Opt-in usage statistics (#263, ADR 0017). Off by default. Nothing runs before the user accepts the consent text, so
 * nothing is stored on the phone before that either (§ 25 TDDDG). Only the events below are sent, each with the
 * properties it lists, never card ids or other collection content. Builds without a PostHog project token have no
 * switch and send nothing.
 */

/** The version of the consent text. A new text needs a new consent; an older accepted version counts as off. */
object UsageStatsConsent {
    const val VERSION = "stats-1"
}

/** Everything the app may send, each with the only property keys allowed for it. */
enum class UsageEvent(val key: String, val allowed: Set<String> = emptySet()) {
    /** A scanned card went straight into the collection. */
    CARD_ADDED("card_added", setOf(PROP_LANGUAGE)),

    /** A scan was unsure and went to Review: together with [CARD_ADDED] the share of unsure scans. */
    SCAN_TO_REVIEW("scan_to_review", setOf(PROP_LANGUAGE)),

    /** The user added a language pack. */
    LANGUAGE_ADDED("language_added", setOf(PROP_LANGUAGE)),

    /** The user made a custom collection. */
    COLLECTION_CREATED("collection_created"),
}

const val PROP_LANGUAGE = "language"

/** Sends an event if the user turned statistics on; otherwise it does nothing. */
fun interface UsageEvents {
    fun capture(event: UsageEvent, properties: Map<String, String>)

    fun capture(event: UsageEvent) = capture(event, emptyMap())

    companion object {
        val NONE = UsageEvents { _, _ -> }
    }
}

/** The SDK behind the statistics, an interface so the consent rules can be tested without it. */
interface UsageStatsClient {
    /** Sets up the SDK. Called only with consent, at most once until [stopAndErase]. */
    fun start()

    fun capture(event: String, properties: Map<String, Any>)

    /** Stops sending and deletes the SDK's id and unsent events on the phone. Safe to call when never started. */
    fun stopAndErase()
}

/**
 * The consent rules around [client]: the SDK starts only after the current consent text was accepted, events are
 * filtered against [UsageEvent.allowed], and withdrawing erases what the SDK stored.
 */
class UsageStats(
    /** The consent version the user accepted, or null. */
    private val acceptedConsent: () -> String?,
    private val client: UsageStatsClient?,
) : UsageEvents {
    private val lock = Any()
    private var started = false

    /** A build with a project token: the Settings switch is shown. */
    val available: Boolean get() = client != null

    val enabled: Boolean get() = client != null && acceptedConsent() == UsageStatsConsent.VERSION

    /** At app start, and right after consent: starts the SDK if statistics are on. */
    fun startIfEnabled() = synchronized(lock) {
        if (!enabled || started) return@synchronized
        client?.start()
        started = true
    }

    /** After withdrawal (the consent is already cleared): stop and erase, also what an earlier app run left. */
    fun stop() = synchronized(lock) {
        client?.stopAndErase()
        started = false
    }

    override fun capture(event: UsageEvent, properties: Map<String, String>) {
        synchronized(lock) { if (!started || !enabled) return }
        client?.capture(event.key, allowedProperties(event, properties))
    }

    companion object {
        /** Language codes as the packs name them ("en", "ja", "zh-tw"); anything else is dropped. */
        private val LANGUAGE = Regex("[a-z]{2,3}(-[a-z]{2,4})?")

        fun allowedProperties(event: UsageEvent, properties: Map<String, String>): Map<String, Any> =
            properties.filter { (key, value) ->
                key in event.allowed && when (key) {
                    PROP_LANGUAGE -> LANGUAGE.matches(value)
                    else -> false
                }
            }
    }
}
