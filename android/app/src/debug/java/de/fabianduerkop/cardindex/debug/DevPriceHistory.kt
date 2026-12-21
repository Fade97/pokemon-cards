// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.debug

import android.content.res.AssetManager
import de.fabianduerkop.cardindex.data.db.CardIndexDatabase
import de.fabianduerkop.cardindex.data.db.PriceHistoryEntity
import de.fabianduerkop.cardindex.data.prices.HistoryRefresh
import de.fabianduerkop.cardindex.data.prices.LocalPriceHistory
import de.fabianduerkop.cardindex.data.prices.PriceHistoryCodec
import de.fabianduerkop.cardindex.data.prices.PriceHistoryJson
import de.fabianduerkop.cardindex.data.prices.PricePoint
import de.fabianduerkop.cardindex.data.prices.PriceRepository
import de.fabianduerkop.cardindex.data.prices.PriceShards
import de.fabianduerkop.cardindex.data.prices.RefreshResult
import de.fabianduerkop.cardindex.data.prices.WEEK_DAYS
import de.fabianduerkop.cardindex.data.prices.weekPoints
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.model.PriceVariant
import java.io.IOException
import java.time.LocalDate
import java.time.YearMonth
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONException
import org.json.JSONObject

/** Shareable Dev APKs have no bearer token. Seed Room from real importer files and keep adding observed weeks. */
internal class DevPriceHistory(
    private val assets: AssetManager,
    private val db: CardIndexDatabase,
    private val prices: PriceRepository,
) : LocalPriceHistory {
    private data class Series(val card: String, val source: PriceSource, val variant: PriceVariant, val month: YearMonth)

    override suspend fun refresh(ids: List<String>, from: LocalDate, today: LocalDate): HistoryRefresh = withContext(Dispatchers.IO) {
        val dao = db.priceHistoryDao()
        val first = YearMonth.from(from)
        val last = YearMonth.from(today)
        val refresh = prices.refresh(ids)
        var updated = 0
        for (batch in ids.chunked(500)) {
            val series = mutableMapOf<Series, MutableMap<LocalDate, Long>>()
            fun add(id: String, source: PriceSource, variant: PriceVariant, point: PricePoint) {
                val key = Series(id, source, variant, YearMonth.from(point.date))
                if (key.month in first..last && point.date <= today) {
                    series.getOrPut(key) { sortedMapOf() }[point.date] = point.amountMinor
                }
            }
            fun merge(row: PriceHistoryEntity) {
                PriceHistoryCodec.points(row).forEach { add(row.cardId, row.source, row.variant, it) }
            }

            val cached = dao.historyFor(batch, first.toString())
            cached.forEach(::merge)
            try {
                for ((set, cards) in batch.groupBy(PriceShards::of)) {
                    for (file in assets.list("history/$set").orEmpty()) {
                        if (file !in "$first.json".."$last.json") continue
                        val json = assets.open("history/$set/$file").bufferedReader().use { JSONObject(it.readText()) }
                        val history = PriceHistoryJson.parseFile(json, cards.toSet())
                        history.cards.values.forEach { it.forEach(::merge) }
                    }
                }
            } catch (e: IOException) {
                return@withContext HistoryRefresh.Failed(e)
            } catch (e: JSONException) {
                return@withContext HistoryRefresh.Failed(IOException("Invalid Dev history", e))
            }
            for (quote in db.catalogDao().pricesFor(batch)) {
                val date = quote.weekAgoDate
                val amount = quote.weekAgoMinor
                if (date != null && amount != null) add(quote.cardId, quote.source, quote.variant, PricePoint(date, amount))
                val end = quote.weekStart?.plusDays(WEEK_DAYS - 1L) ?: continue
                quote.weekPoints(end).forEach { add(quote.cardId, quote.source, quote.variant, it) }
            }
            val rows = series.map { (key, days) ->
                PriceHistoryCodec.entity(key.card, key.source, key.variant, key.month, days.toList())
            }
            val changed = rows - cached.toSet()
            if (changed.isNotEmpty()) dao.insertHistory(changed)
            updated += changed.distinctBy { it.cardId to it.month }.size
            if (rows.isEmpty() && refresh is RefreshResult.Failed) return@withContext HistoryRefresh.Failed(refresh.cause)
        }
        dao.pruneBefore(last.minusMonths(13).toString())
        HistoryRefresh.Updated(updated)
    }
}
