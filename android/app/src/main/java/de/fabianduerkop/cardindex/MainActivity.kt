// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex

import android.content.pm.ActivityInfo
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.lifecycleScope
import de.fabianduerkop.cardindex.data.alerts.PriceAlertNotifications
import de.fabianduerkop.cardindex.data.appContainer
import de.fabianduerkop.cardindex.data.packs.PackSyncWorker
import de.fabianduerkop.cardindex.ui.CardIndexApp
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import kotlinx.coroutines.launch

// Use the shortest side so a phone launched sideways still opens in portrait.
internal fun appOrientation(smallestWidthDp: Int): Int =
    if (smallestWidthDp < 600) ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
    else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        requestedOrientation = appOrientation(resources.configuration.smallestScreenWidthDp)
        schedulePackWork()
        if (PriceAlertNotifications.declared(this)) PriceAlertNotifications.createChannel(this)
        lifecycleScope.launch { appContainer.priceAlerts.syncSchedule() }
        setContent { LumifoilTheme { CardIndexApp() } }
    }

    /**
     * The installed packs into the catalog where it lacks them (after an update, #241), the daily catalog poll, plus a
     * sync now when the wanted languages are not all installed (a download that was interrupted, or packs to fetch
     * again after a restore from backup, which leaves them out).
     */
    private fun schedulePackWork() {
        val packs = appContainer.packs
        PackSyncWorker.schedulePolling(this)
        lifecycleScope.launch { packs.fillCatalogFromInstalled() }
        val installed = packs.installed.value
        if (packs.wanted != installed.packs.keys || installed.broken.isNotEmpty() || installed.modelBroken) {
            PackSyncWorker.enqueue(this)
        }
    }
}
