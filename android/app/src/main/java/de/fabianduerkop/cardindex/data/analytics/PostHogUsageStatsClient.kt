// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.data.analytics

import android.content.Context
import com.posthog.PersonProfiles
import com.posthog.PostHog
import com.posthog.android.PostHogAndroid
import com.posthog.android.PostHogAndroidConfig
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

/**
 * PostHog (EU cloud) for the opt-in statistics (#263, ADR 0017), configured to send as little as possible: anonymous
 * events only (no person profiles), no session replay, autocapture, screen views, surveys, feature flags, remote
 * config, error tracking or GeoIP. The app lifecycle events (installed, updated, opened, backgrounded) stay on, for
 * retention. [stripDeviceProperties] removes the device properties that identify more than the model and Android
 * version. The PostHog project must also discard client IPs (a project setting, ADR 0017).
 */
class PostHogUsageStatsClient(
    private val context: Context,
    private val projectToken: String,
    private val host: String,
) : UsageStatsClient {
    override fun start() {
        PostHogAndroid.setup(context, config())
    }

    internal fun config(): PostHogAndroidConfig =
        PostHogAndroidConfig(
            projectToken = projectToken,
            host = host,
            captureApplicationLifecycleEvents = true,
            captureDeepLinks = false,
            captureScreenViews = false,
            capturePushNotificationSubscriptions = false,
            capturePushNotificationOpened = false,
        ).apply {
            personProfiles = PersonProfiles.NEVER
            setDefaultPersonProperties = false
            sessionReplay = false
            surveys = false
            preloadFeatureFlags = false
            sendFeatureFlagEvent = false
            persistOptOut = false // UsageStats owns consent, including re-enabling after withdrawal.
            disableGeoIp = true
            addBeforeSend { event ->
                event.properties?.let { stripDeviceProperties(it) }
                event
            }
            httpClient = analyticsClient(host)
        }

    // SDK 4 always fetches remote config, even with flag preloading off. Answer it locally
    // and only allow the SDK's analytics endpoint through this dedicated client.
    private fun analyticsClient(host: String): OkHttpClient {
        val events = "${host.trimEnd('/')}/i/v1/analytics/events".toHttpUrl()
        return OkHttpClient.Builder().followRedirects(false).addInterceptor { chain ->
            val request = chain.request()
            if (request.method == "POST" && request.url == events) {
                chain.proceed(request)
            } else {
                val config = request.method == "GET" && request.url.encodedPath.endsWith("/config")
                Response.Builder()
                    .request(request)
                    .protocol(Protocol.HTTP_1_1)
                    .code(if (config) 200 else 403)
                    .message(if (config) "Local configuration" else "Disabled")
                    .body("{}".toResponseBody())
                    .build()
            }
        }.build()
    }

    override fun capture(event: String, properties: Map<String, Any>) {
        PostHog.capture(event = event, properties = properties)
    }

    override fun stopAndErase() {
        // Opt out first: close() flushes the queue. reset() would keep the SDK's device id, so its files go instead.
        PostHog.optOut()
        PostHog.close()
        context.deleteSharedPreferences("posthog-android-$projectToken")
        context.cacheDir.listFiles { file -> file.name.startsWith("posthog-disk-") }?.forEach { it.deleteRecursively() }
    }

    companion object {
        /** Device properties PostHog adds that would make a phone easier to single out than model + Android version. */
        val DROPPED_PROPERTIES = setOf(
            "\$device_name",
            "\$network_carrier",
            "\$network_wifi",
            "\$network_bluetooth",
            "\$network_cellular",
            "\$user_agent",
            "\$raw_user_agent",
            "\$timezone",
            "\$screen_density",
            "\$screen_height",
            "\$screen_width",
            "\$app_name",
            "\$app_namespace",
            "\$is_sideloaded",
        )

        fun stripDeviceProperties(properties: MutableMap<String, Any>): Map<String, Any> {
            properties.keys.removeAll(DROPPED_PROPERTIES)
            return properties
        }
    }
}
