// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.review

/**
 * The item Review shows (#275). [requested] says [current] is the scan the caller asked for; [requestedGone] says
 * that scan left the queue elsewhere, so Review reports it instead of showing another one in its place.
 */
internal data class ReviewPick<T>(val current: T?, val requested: Boolean = false, val requestedGone: Boolean = false)

/**
 * Picks the item to show from [queue] (oldest first). Without [requestedId] it is the oldest open item, as before.
 * With one it is that item, wherever it waits; once the user confirmed, removed or skipped it on this screen
 * ([written], [skipped]) the oldest open item follows. If it is neither in the queue nor handled here, nothing is
 * shown: a different card in its place could be confirmed by mistake.
 */
internal fun <T> pickReviewItem(
    queue: List<T>,
    id: (T) -> Long,
    requestedId: Long?,
    written: Set<Long>,
    skipped: Set<Long>,
): ReviewPick<T> {
    val open = queue.filter { id(it) !in skipped && id(it) !in written }
    if (requestedId == null || requestedId in written || requestedId in skipped) return ReviewPick(open.firstOrNull())
    val requested = open.firstOrNull { id(it) == requestedId }
        ?: return ReviewPick(current = null, requestedGone = true)
    return ReviewPick(requested, requested = true)
}
