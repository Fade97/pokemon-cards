// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.theme.Spacing

/*
 * Saved, the wishlist (#134) as a tab of the Collection home: wanted prints with art, prices and sorting. They are not
 * copies, so they count nowhere else. A print the user owns now says so and stays until removed.
 */

/** Above the saved rows: wishes never count as owned or in the value; Find opens Search. */
@Composable
internal fun SavedIntro(onFind: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(start = Spacing.gutter, end = Spacing.gutter - Spacing.sm, top = Spacing.sm),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
    ) {
        Text(
            stringResource(R.string.wishlist_hint),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.weight(1f),
        )
        TextAction(stringResource(R.string.wishlist_find), onClick = onFind)
    }
}

/** One saved print: [LibraryEntry] with "You own it now" once a copy exists, and Remove. */
@Composable
internal fun SavedEntry(row: LibraryRow, onClick: () -> Unit, onRemove: () -> Unit, divider: Boolean, modifier: Modifier = Modifier) {
    LibraryEntry(
        row,
        onClick = onClick,
        // Wanted cards aren't in the value, so their prices never say "not in the total".
        totalCurrency = null,
        ownedMark = true,
        showSet = true,
        divider = divider,
        note = if (row.quantity > 0) stringResource(R.string.wishlist_found) else null,
        onRemove = onRemove,
        removeLabel = stringResource(R.string.wishlist_remove_description, row.card.name),
        modifier = modifier,
    )
}
