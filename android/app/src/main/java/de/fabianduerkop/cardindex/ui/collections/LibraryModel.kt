// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.collections.CollectionRepository
import de.fabianduerkop.cardindex.data.db.CardEntity
import de.fabianduerkop.cardindex.data.db.CachedPriceEntity
import de.fabianduerkop.cardindex.data.db.OwnedCopyEntity
import de.fabianduerkop.cardindex.data.db.PriceHistoryEntity
import de.fabianduerkop.cardindex.data.db.WantedWithCard
import de.fabianduerkop.cardindex.data.images.ImageQuality
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.data.prices.*
import de.fabianduerkop.cardindex.data.scan.CopyDefaults
import de.fabianduerkop.cardindex.model.PriceSource
import de.fabianduerkop.cardindex.ui.components.cardImageModel
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import java.io.File
import java.time.LocalDate
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.*

internal data class PrintKey(val id: String, val language: String)
internal val CardEntity.key get() = PrintKey(id, language)

internal data class LibraryRow(
    val card: CardEntity,
    val total: Int?,
    val quantity: Int,
    val quote: PriceQuote?,
    val weekly: PublicWeeklyChange?,
    val points: List<PricePoint>,
    val setName: String?,
    val ownPhoto: File? = null,
)

internal enum class LibrarySort(val title: Int) {
    VALUE(R.string.collections_sort_value), NAME(R.string.library_name), NUMBER(R.string.collections_sort_number),
    NEWEST(R.string.collections_sort_newest),
}

internal fun List<LibraryRow>.ordered(sort: LibrarySort, currency: String): List<LibraryRow> = when (sort) {
    LibrarySort.VALUE -> sortedWith(
        compareByDescending<LibraryRow> { it.quote?.currency == currency }
            .thenBy { it.quote?.currency.orEmpty().ifEmpty { "~" } }
            .thenByDescending { it.quote?.amountMinor },
    )
    LibrarySort.NAME -> sortedBy { it.card.name.lowercase() }
    LibrarySort.NUMBER -> sortedWith(compareBy({ it.card.numberKey.toIntOrNull() ?: Int.MAX_VALUE }, { it.card.numberKey }))
    LibrarySort.NEWEST -> this
}

/** Rank once by unit price across sets. Resolve only enough images for the fan, back to front. */
internal class LibraryFan(owned: List<LibraryRow>, currency: String, private val preferOwn: Boolean) {
    private val ranked = owned.ordered(LibrarySort.VALUE, currency)

    fun images(failed: Set<Any> = emptySet()): List<Any> = ranked.asSequence()
        .mapNotNull { cardImageModel(it.card, it.ownPhoto, preferOwn, ImageQuality.LOW, failed) }
        .take(3)
        .toList()
        .asReversed()
}

/** One row per language-specific print. Price the same variant as detail, while totals count every copy. */
internal class LibraryPrices(
    val source: PriceSource,
    val prices: Map<String, List<CachedPriceEntity>>,
    private val history: Map<String, List<PriceHistoryEntity>>,
    private val today: LocalDate,
    private val latestCopies: Map<PrintKey, OwnedCopyEntity> = emptyMap(),
) {
    fun row(
        card: CardEntity,
        total: Int?,
        quantity: Int,
        set: String?,
        copy: OwnedCopyEntity? = latestCopies[card.key],
        ownPhoto: File? = null,
    ): LibraryRow {
        val finish = copy?.finish ?: CopyDefaults.finishFor(card.printings)
        val edition = copy?.edition ?: CopyDefaults.edition
        val cached = prices[card.id].orEmpty()
        val (main, other) = PriceSelection.pair(cached, source, finish, edition, card.language)
        val quote = main ?: other
        val points = if (quote == null) emptyList() else history[card.id].orEmpty()
            .filter { it.source == quote.source && it.variant == quote.variant }
            .flatMap(PriceHistoryCodec::points).filter { !it.date.isBefore(today.minusDays(30)) }
            .distinctBy { it.date }.sortedBy { it.date }
            // A series that stopped (the import paused) says nothing about today's price: no line, no change.
            .takeIf { it.size >= 2 && !it.last().date.isBefore(today.minusDays(WeeklyPriceChange.MAX_GAP_DAYS)) }
            .orEmpty()
        val weekly = quote?.let { WeeklyPriceChange.publicQuote(cached, it, today) }
        return LibraryRow(card, total, quantity, quote, weekly, points, set, ownPhoto)
    }

    /**
     * The hero's change: Pro the 30-day value of today's holdings from the real history, only when the same copies
     * are priced at both ends and the series reaches back the whole month; otherwise (and for free users) the 7-day
     * comparison from the price files. Null when neither is known. Never estimated.
     */
    fun change(copies: List<OwnedCopyEntity>, value: CollectionValue): LibraryChange? {
        if (history.isNotEmpty()) {
            val days = PriceHistorySelection.portfolio(copies, history, source, today.minusDays(MONTH_DAYS), prices)
            val first = days.firstOrNull()
            val last = days.lastOrNull()
            if (first != null && last != null && first.date != last.date && first.valueMinor > 0 &&
                first.pricedCopies == last.pricedCopies && last.pricedCopies == value.pricedCopies &&
                !first.date.isAfter(today.minusDays(MONTH_DAYS - 2)) &&
                !last.date.isBefore(today.minusDays(WeeklyPriceChange.MAX_GAP_DAYS))
            ) {
                return LibraryChange.Amount(first.valueMinor, last.valueMinor, source.currency, first.date)
            }
        }
        return WeeklyPriceChange.publicCopies(copies, prices, source, today)?.let { LibraryChange.Week(it) }
    }

    private companion object {
        const val MONTH_DAYS = 30L
    }
}

/** What the hero says about the collection's movement: Pro amounts, or the public weekly percentage (#186). */
internal sealed interface LibraryChange {
    data class Amount(val startMinor: Long, val endMinor: Long, val currency: String, val since: LocalDate) : LibraryChange
    data class Week(val trend: PublicWeeklyChange) : LibraryChange
}

internal val CollectionsUiState.homeSets: List<SetRowUi>
    get() = listOfNotNull(featured) + otherSets

internal data class LibraryState(
    val owned: List<LibraryRow>,
    val saved: List<LibraryRow>,
    val overview: CollectionsUiState,
    val change: LibraryChange?,
    /** Copies that sit in more than one binder, so binder values add up to more than the collection value. */
    val sharedCopies: Int = 0,
)

/** The three tabs of the single Collection home (audit 2026-12-14). */
internal enum class LibraryPage { COLLECTIONS, OWNED, SAVED }

/** Owned as one row per language-specific print, or one per copy record (the former All cards list). */
internal enum class OwnedMode { PRINTS, COPIES }

/**
 * The tab a start opens on, from the section remembered by the retired manager (AppSettings.collectionsView):
 * the wishlist becomes Saved, sets and binders the Collections tab.
 */
internal fun libraryPageFor(stored: CollectionsView): LibraryPage = when (stored) {
    CollectionsView.WISHLIST -> LibraryPage.SAVED
    CollectionsView.OWNED -> LibraryPage.OWNED
    CollectionsView.SETS, CollectionsView.BINDERS -> LibraryPage.COLLECTIONS
}

internal fun LibraryPage.storedView(): CollectionsView = when (this) {
    LibraryPage.COLLECTIONS -> CollectionsView.SETS
    LibraryPage.SAVED -> CollectionsView.WISHLIST
    LibraryPage.OWNED -> CollectionsView.OWNED
}

/** Copies counted in two or more binders: each binder values them, the collection total only once. */
internal fun sharedCopies(members: Map<Long, Set<Long>>): Int =
    members.values.flatten().groupingBy { it }.eachCount().count { it.value > 1 }

/** The sum of the binder values in [currency]; what the overlap note compares with the collection value. */
internal fun binderSumMinor(values: Collection<CollectionValue>, currency: String): Long =
    values.filter { it.currency == currency }.sumOf { it.amountMinor }

/** The home's review shortcut shows only while scans wait; null hides it. */
internal fun pendingReviewBadge(count: Int): Int? = count.takeIf { it > 0 }

@OptIn(ExperimentalCoroutinesApi::class)
internal class LibraryModel(
    private val repository: CollectionRepository,
    private val prices: PriceRepository,
    source: Flow<PriceSource>,
    private val history: PriceHistoryRepository,
    private val pro: Flow<Boolean>,
    pinnedSet: Flow<String?>,
    photos: Flow<OwnPhotos>,
    pendingReviews: Flow<Int> = flowOf(0),
) : ViewModel() {
    /** Scans waiting in the review queue, the same count the Scan tab shows. */
    val pendingReviews: StateFlow<Int> = pendingReviews.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), 0)

    private val snapshots = pro.distinctUntilChanged().flatMapLatest { enabled ->
        if (enabled) history.observeAll(history.today().minusDays(30)) else flowOf(emptyMap())
    }
    private val copies = repository.observeAllCopies()
    private val markets = combine(source, prices.observeAll(), snapshots) { market, quotes, rows ->
        LibraryPrices(market, quotes, rows, history.today())
    }

    // An owned search hit uses the same language-specific finish and edition as its detail.
    val searchMarket = combine(source, prices.observeAll(), snapshots, copies) { market, quotes, rows, owned ->
        val latest = owned.asReversed().associate { it.card.key to it.copy }
        LibraryPrices(market, quotes, rows, history.today(), latest)
    }.flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), null)

    private val home = combine(
        copies, repository.observeSetCompletion(null), repository.observeCustomCollections(),
    ) { owned, sets, binders ->
        CollectionsBase(emptyList(), emptySet(), owned, sets, binders)
    }
    private val covers = combine(repository.observeCollectionCopyIds(), photos, pinnedSet, ::Triple)

    val library = combine(home, repository.observeWishlist(), markets, covers) { base, saved, market, (members, photos, pinned) ->
        val copies = base.copies
        val overview = collectionOverview(base, market.prices, market.source, pinned, members, photos)
        val groups = copies.groupBy { it.card.key }
        val owned = groups.values.map { group ->
            val item = group.first()
            market.row(
                item.card, item.set.printedTotal, group.sumOf { it.copy.quantity }, item.set.name, item.copy,
                ownPhoto = group.firstNotNullOfOrNull { photos.of(it.copy.uuid) },
            )
        }
        // The manager groups found wishes separately. Here "Newest" is chronological across both groups.
        val wishlist = saved.sortedWith(compareByDescending<WantedWithCard> { it.wanted.createdAt }
            .thenByDescending { it.wanted.id }).map { item ->
            market.row(item.card, item.set.printedTotal, item.owned, item.set.name, groups[item.card.key]?.first()?.copy)
        }
        val all = copies.map { it.copy }
        LibraryState(owned, wishlist, overview, market.change(all, requireNotNull(overview.value)), sharedCopies(members))
    }.flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), null)

    fun createCollection(name: String, description: String?) {
        viewModelScope.launch { repository.createCollection(name, description) }
    }

    /** Removes a saved print; [restoreSaved] puts it back for Undo. */
    fun removeSaved(card: CardEntity) {
        viewModelScope.launch { repository.removeFromWishlist(card.id, card.language) }
    }

    fun restoreSaved(card: CardEntity) {
        viewModelScope.launch { repository.addToWishlist(card.id, card.language) }
    }

    // Only the collection route subscribes. Repository batching and cache ages apply to every owned print.
    suspend fun refreshLibrary() {
        val ids = library.filterNotNull().map { state ->
            (state.owned + state.saved).mapTo(linkedSetOf()) { it.card.id }
        }.distinctUntilChanged()
        combine(ids, pro.distinctUntilChanged()) { cards, enabled -> cards to enabled }
            .collectLatest { (cards, enabled) ->
                if (cards.isEmpty()) return@collectLatest
                prices.refresh(cards)
                if (enabled) history.refresh(cards, HistoryRange.MONTH.from(history.today()))
            }
    }

    // Search refreshes only the visible page, never the entire installed catalogue.
    // Offline or a backend error leaves the cached prices; the rows simply show none.
    suspend fun refresh(ids: List<String>) {
        if (ids.isEmpty()) return
        // The repository returns RefreshResult.Failed on network errors and keeps cached prices.
        prices.refresh(ids.distinct().take(MAX_REFRESH))
    }

    private companion object {
        /** At most this many cards per refresh: a few pages of search results, never the catalogue. */
        const val MAX_REFRESH = 200
    }
}

@Composable
internal fun libraryModel(): LibraryModel = viewModel(factory = containerViewModelFactory { c, _ ->
    LibraryModel(
        c.collections, c.prices, c.primaryPriceSource, c.priceHistory, c.entitlements.isPro, c.settings.featuredSetFlow, c.ownPhotos,
        pendingReviews = c.database.reviewDao().observeCount(),
    )
})
