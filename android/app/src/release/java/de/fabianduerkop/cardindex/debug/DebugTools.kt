// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.debug

import android.content.res.AssetManager
import de.fabianduerkop.cardindex.data.db.CardIndexDatabase
import de.fabianduerkop.cardindex.data.prices.LocalPriceHistory
import de.fabianduerkop.cardindex.data.prices.PriceRepository
import de.fabianduerkop.cardindex.data.AppContainer
import de.fabianduerkop.cardindex.data.scan.ReviewQueueRepository

/** Release builds have no debug tools; see the debug source set. */
object DebugTools {
    @Suppress("UNUSED_PARAMETER")
    fun localHistory(assets: AssetManager, db: CardIndexDatabase, prices: PriceRepository): LocalPriceHistory? =
        null

    const val AVAILABLE = false

    @Suppress("UNUSED_PARAMETER")
    suspend fun addSampleData(container: AppContainer) = Unit

    @Suppress("UNUSED_PARAMETER")
    suspend fun addSampleReviewItems(queue: ReviewQueueRepository) = Unit
}
