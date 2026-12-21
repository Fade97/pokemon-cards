// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.collections.CollectionRepository
import de.fabianduerkop.cardindex.data.db.CopyWithCard
import de.fabianduerkop.cardindex.ui.components.CardImage
import de.fabianduerkop.cardindex.ui.components.JoinedText
import de.fabianduerkop.cardindex.ui.components.PlaceholderText
import de.fabianduerkop.cardindex.ui.components.PrimaryButton
import de.fabianduerkop.cardindex.ui.components.SecondaryButton
import de.fabianduerkop.cardindex.ui.components.demoModalModifier
import de.fabianduerkop.cardindex.ui.components.padCollectorNumber
import de.fabianduerkop.cardindex.ui.containerViewModelFactory
import de.fabianduerkop.cardindex.ui.theme.Spacing
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** A destructive action asks once more, naming what stays and what goes; Cancel is the safe default. */
@Composable
internal fun ConfirmDeleteDialog(
    title: String,
    text: String,
    confirm: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        modifier = demoModalModifier(),
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(confirm, color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

/**
 * A binder's copy in one compact line pair: small art, name, then number · set · copy · language, and the price at the
 * end. Narrow widths or large fonts move the price under the text, as [CopyRow] does.
 */
@Composable
internal fun BinderCopyRow(
    item: CopyWithCard,
    onClick: () -> Unit,
    trailing: @Composable (stacked: Boolean) -> Unit,
) {
    val fontScale = LocalDensity.current.fontScale
    BoxWithConstraints(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)) {
        val stacked = isNarrowRow(maxWidth, fontScale)
        Column(Modifier.fillMaxWidth().padding(horizontal = ScreenPadding)) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = Spacing.touchTarget).padding(vertical = Spacing.sm),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CardImage(
                    card = item.card,
                    localId = item.card.localId,
                    printedTotal = item.set.printedTotal,
                    modifier = Modifier.padding(end = Spacing.md).width(32.dp),
                )
                Column(Modifier.weight(1f)) {
                    Text(
                        item.card.name,
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    JoinedText(
                        copyMeta(item),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    if (stacked) Column(Modifier.padding(top = Spacing.xxs)) { trailing(true) }
                }
                if (!stacked) trailing(false)
            }
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

@Composable
private fun copyMeta(item: CopyWithCard): List<String> = listOf(
    padCollectorNumber(item.card.localId, item.set.printedTotal.takeIf { it > 0 }) +
        (item.set.printedTotal.takeIf { it > 0 }?.let { "/$it" } ?: ""),
    item.set.name,
    stringResource(R.string.collections_copy_line, item.copy.quantity, copyDescription(item.copy)),
)

/**
 * Owned copies not yet in binder [collectionId] (#174 follow-up, screen audit): adding links existing copies to the
 * binder, it never makes new ones. A copy already in the binder is not offered, and the membership insert ignores a
 * row that exists, so two taps never double it.
 */
internal class AddCopiesViewModel(
    private val repository: CollectionRepository,
    private val collectionId: Long,
) : ViewModel() {
    val candidates: StateFlow<List<CopyWithCard>?> = combine(
        repository.observeAllCopies(),
        repository.observeCollectionCopyIds(),
    ) { copies, memberships ->
        val inBinder = memberships[collectionId].orEmpty()
        copies.filter { it.copy.id !in inBinder }
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** Links [copyIds] to the binder in one transaction; ids of copies or a binder deleted meanwhile are skipped. */
    fun add(copyIds: Set<Long>) {
        if (copyIds.isEmpty()) return
        viewModelScope.launch { repository.addCopiesToBinder(collectionId, copyIds) }
    }
}

/** Picks owned copies to add to binder [collectionId]; filters by name, number or set as the user types. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AddCopiesSheet(collectionId: Long, binderName: String, onDismiss: () -> Unit) {
    val viewModel: AddCopiesViewModel = viewModel(
        key = "add-copies-$collectionId",
        factory = containerViewModelFactory { container, _ ->
            AddCopiesViewModel(container.collections, collectionId)
        },
    )
    val candidates by viewModel.candidates.collectAsStateWithLifecycle()
    var query by rememberSaveable { mutableStateOf("") }
    var chosen by rememberSaveable { mutableStateOf(setOf<Long>()) }
    val shown = candidates.orEmpty().filter { matchesQuery(it, query) }
    ModalBottomSheet(
        modifier = demoModalModifier(),
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(Modifier.navigationBarsPadding()) {
            Text(
                stringResource(R.string.binder_add_copies_title, binderName),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.padding(horizontal = ScreenPadding).semantics { heading() },
            )
            Text(
                stringResource(R.string.binder_add_copies_hint),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = ScreenPadding, vertical = Spacing.xs),
            )
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                label = { Text(stringResource(R.string.binder_add_copies_search)) },
                singleLine = true,
                shape = MaterialTheme.shapes.medium,
                modifier = Modifier.fillMaxWidth().padding(horizontal = ScreenPadding, vertical = Spacing.sm),
            )
            when {
                candidates == null -> Unit
                candidates.orEmpty().isEmpty() -> PlaceholderText(
                    stringResource(R.string.binder_add_copies_none),
                    Modifier.padding(horizontal = ScreenPadding, vertical = Spacing.md),
                )
                shown.isEmpty() -> PlaceholderText(
                    stringResource(R.string.binder_add_copies_no_match),
                    Modifier.padding(horizontal = ScreenPadding, vertical = Spacing.md),
                )
                else -> LazyColumn(Modifier.weight(1f, fill = false)) {
                    items(shown, key = { it.copy.id }) { item ->
                        val selected = item.copy.id in chosen
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .toggleable(selected, role = Role.Checkbox) { on ->
                                    chosen = if (on) chosen + item.copy.id else chosen - item.copy.id
                                }
                                .heightIn(min = Spacing.touchTarget)
                                .padding(horizontal = ScreenPadding, vertical = Spacing.xs),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(item.card.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                JoinedText(
                                    copyMeta(item) + languageName(item.card.language),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            Checkbox(checked = selected, onCheckedChange = null)
                        }
                    }
                }
            }
            HorizontalDivider(Modifier.padding(top = Spacing.sm), color = MaterialTheme.colorScheme.outlineVariant)
            Row(
                Modifier.fillMaxWidth().padding(horizontal = ScreenPadding, vertical = Spacing.md),
                horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
            ) {
                SecondaryButton(stringResource(R.string.cancel), onClick = onDismiss)
                // Only copies that are still offered are added: one taken in elsewhere meanwhile is not sent twice.
                val valid = chosen.filterTo(HashSet()) { id -> candidates.orEmpty().any { it.copy.id == id } }
                PrimaryButton(
                    text = if (valid.isEmpty()) {
                        stringResource(R.string.binder_add_copies_action_none)
                    } else {
                        pluralStringResource(R.plurals.binder_add_copies_action, valid.size, valid.size)
                    },
                    onClick = {
                        viewModel.add(valid)
                        onDismiss()
                    },
                    enabled = valid.isNotEmpty(),
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

private fun matchesQuery(item: CopyWithCard, query: String): Boolean {
    val q = query.trim()
    if (q.isEmpty()) return true
    return item.card.name.contains(q, ignoreCase = true) ||
        item.set.name.contains(q, ignoreCase = true) ||
        item.card.localId.trimStart('0').equals(q.trimStart('0'), ignoreCase = true)
}
