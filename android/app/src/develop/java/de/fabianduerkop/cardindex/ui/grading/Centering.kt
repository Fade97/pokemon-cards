// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.content.Context
import de.fabianduerkop.cardindex.data.appContainer
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.TimeUnit

private const val ENDPOINT = "https://bursts.foilark.app/v1/android-centering"
private const val MAX_BYTES = 1024L

/** Only aggregate measurements for this detector version. A card keeps one revision for both sides. */
internal data class CenteringProfile(val revision: Long, val cards: Int, val front: Double, val back: Double) {
    fun applyTo(borders: Borders?, isFront: Boolean): Borders? {
        val scale = if (isFront) front else back
        return borders?.copy(horizontalScale = scale, verticalScale = scale)
    }

    companion object {
        fun parse(text: String): CenteringProfile? = runCatching {
            val doc = JSONObject(text)
            require(doc.get("format") == 1)
            val revision = doc.get("revision").toString().toLong()
            val cards = doc.get("cards") as Int
            require(doc.get("revision") is Number && revision in 1..9007199254740991L && cards in 5..1000000)
            fun scale(key: String) = (doc.get(key) as Number).toDouble().also { require(it in 0.5..1.5) }
            CenteringProfile(revision, cards, scale("front"), scale("back"))
        }.getOrNull()
    }
}

/** No pairing credential, images or results accompany the public profile request. */
internal class CenteringStore(private val context: Context) {
    private val cache = context.getSharedPreferences("grading-centering", Context.MODE_PRIVATE)

    fun local(): CenteringProfile {
        val bundled = context.assets.open("centering.json").bufferedReader().use { it.readText() }
        val fallback = checkNotNull(CenteringProfile.parse(bundled))
        val saved = cache.getString("profile", null)?.let(CenteringProfile::parse)
        return saved?.takeIf { it.revision > fallback.revision } ?: fallback
    }

    fun refresh(client: OkHttpClient = context.appContainer.httpClient): CenteringProfile? {
        val text = runCatching {
            val request = Request.Builder().url(ENDPOINT).build()
            client.newBuilder().callTimeout(5, TimeUnit.SECONDS).followRedirects(false).build()
                .newCall(request).execute().use { response ->
                    if (response.code != 200 || response.body.source().request(MAX_BYTES + 1)) return null
                    response.body.string()
                }
        }.getOrNull() ?: return null
        val newer = CenteringProfile.parse(text) ?: return null
        synchronized(CenteringStore::class.java) {
            if (newer.revision <= local().revision) return null
            cache.edit().putString("profile", text).apply()
        }
        return newer
    }
}
