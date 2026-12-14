// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.ui.components.PrimaryButton
import de.fabianduerkop.cardindex.ui.components.TextAction
import de.fabianduerkop.cardindex.ui.components.focusRing
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import de.fabianduerkop.cardindex.ui.theme.Spacing

@Composable
private fun PhotoLabels.summary(): String {
    if (subject == CardSubject.NO_CARD) return stringResource(R.string.capture_background)
    val protection = listOfNotNull(
        if (sleeve != Sleeve.NONE) stringResource(sleeve.title) else null,
        if (holder != Holder.NONE) stringResource(holder.title) else null,
    ).joinToString(" · ").ifEmpty { stringResource(R.string.capture_bare) }
    return listOfNotNull(part?.let { stringResource(it.title) }, protection).joinToString(" · ")
}

@Composable
internal fun CaptureDock(
    vm: CaptureViewModel,
    modifier: Modifier,
    onLabels: () -> Unit,
    onSession: () -> Unit,
    burst: BurstState? = null,
    status: @Composable () -> Unit = {},
) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(topStart = 26.dp, topEnd = 26.dp)
    Surface(modifier, shape = shape, color = colors.surface) {
        Column(Modifier.navigationBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal = Spacing.lg)) {
            Row(
                Modifier.fillMaxWidth().clickable(!vm.busy && burst?.recording == null, role = Role.Button, onClick = onLabels)
                    .padding(vertical = Spacing.lg),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.md),
            ) {
                PrintDiagram(vm.labels.subject)
                Column(Modifier.weight(1f)) {
                    Text(stringResource(vm.labels.subject.title), style = MaterialTheme.typography.titleMedium)
                    Text(vm.labels.summary(), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                }
                Row(
                    Modifier.background(colors.primaryContainer, MaterialTheme.shapes.medium).padding(Spacing.md),
                    horizontalArrangement = Arrangement.spacedBy(Spacing.xs), verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(painterResource(R.drawable.ic_capture_edit), null, Modifier.size(17.dp), tint = colors.onPrimaryContainer)
                    Text(stringResource(R.string.capture_labels), style = MaterialTheme.typography.labelLarge, color = colors.onPrimaryContainer)
                }
            }
            HorizontalDivider()
            if (burst != null) {
                status()
                return@Column
            }
            Row(Modifier.fillMaxWidth().padding(vertical = Spacing.sm), verticalAlignment = Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).heightIn(min = Spacing.touchTarget).clickable(!vm.busy, role = Role.Button, onClick = onSession),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.sm),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
                        vm.photos.takeLast(3).forEach {
                            Thumbnail(it, Modifier.size(30.dp, 40.dp).border(1.dp, colors.surface, MaterialTheme.shapes.extraSmall))
                        }
                    }
                    val n = vm.photos.size
                    Text(pluralStringResource(R.plurals.capture_count, n, n), style = MaterialTheme.typography.titleSmall,
                        modifier = Modifier.weight(1f, fill = false))
                    Icon(painterResource(R.drawable.ic_expand_more), null, Modifier.size(18.dp).rotate(180f))
                }
                TextAction(stringResource(R.string.scan_undo), vm::undo, enabled = !vm.busy && vm.photos.isNotEmpty())
            }
        }
    }
}

@Composable
private fun Thumbnail(photo: LabPhoto, modifier: Modifier) {
    AsyncImage(
        model = photo.image, contentDescription = null, contentScale = ContentScale.Crop,
        modifier = modifier.clip(MaterialTheme.shapes.extraSmall).background(MaterialTheme.colorScheme.surfaceContainerHigh),
    )
}

@Composable
internal fun SessionList(photos: List<LabPhoto>, close: () -> Unit, edit: (LabPhoto) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val pairs = remember(photos) { photos.mapNotNull { it.pairId }.distinct().withIndex().associate { it.value to it.index + 1 } }
    Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.gutter).padding(bottom = Spacing.lg)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
            Text(stringResource(R.string.capture_session), style = MaterialTheme.typography.titleLarge)
            IconButton(onClick = close) { Icon(painterResource(R.drawable.ic_close), stringResource(R.string.action_close)) }
        }
        Text(stringResource(if (photos.isEmpty()) R.string.capture_no_photos else R.string.capture_review),
            Modifier.padding(bottom = Spacing.md), color = colors.onSurfaceVariant)
        LazyColumn(verticalArrangement = Arrangement.spacedBy(Spacing.sm)) {
            itemsIndexed(photos.asReversed(), key = { _, photo -> photo.id }) { index, photo ->
                Surface(onClick = { edit(photo) }, shape = MaterialTheme.shapes.medium, color = colors.surfaceContainer) {
                    Row(
                        Modifier.fillMaxWidth().padding(Spacing.md), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(Spacing.md),
                    ) {
                        Thumbnail(photo, Modifier.size(50.dp, 66.dp))
                        Column(Modifier.weight(1f)) {
                            val pair = photo.pairId?.let { stringResource(R.string.capture_pair, pairs.getValue(it)) }
                            Text(listOfNotNull(stringResource(photo.labels.subject.title), pair).joinToString(" · "),
                                style = MaterialTheme.typography.titleMedium)
                            Text(photo.labels.summary(), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                            Text(stringResource(R.string.capture_image, photos.size - index),
                                style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
                        }
                        Icon(painterResource(R.drawable.ic_chevron_right), null)
                    }
                }
            }
        }
    }
}

@Composable
internal fun LabelEditor(
    initial: PhotoLabels,
    photos: List<LabPhoto>,
    photo: LabPhoto?,
    cancel: () -> Unit,
    tilt: Boolean = false,
    apply: (PhotoLabels) -> Unit,
) {
    var labels by rememberSaveable(photo?.id, stateSaver = LabelSaver) { mutableStateOf(initial) }
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = Spacing.lg).padding(bottom = Spacing.lg),
        verticalArrangement = Arrangement.spacedBy(Spacing.lg),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            val title = if (tilt) stringResource(R.string.tilt_labels)
                else if (photo == null) stringResource(R.string.capture_photo_labels)
                else stringResource(R.string.capture_edit, photos.indexOf(photo) + 1)
            Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            if (photo == null) TextAction(stringResource(R.string.capture_reset), { labels = PhotoLabels() })
            else TextAction(stringResource(R.string.cancel), cancel)
        }
        if (photo != null) {
            AsyncImage(photo.image, null, Modifier.fillMaxWidth().height(160.dp), contentScale = ContentScale.Fit)
        }
        Column(Modifier.selectableGroup(), verticalArrangement = Arrangement.spacedBy(Spacing.sm)) {
            Text(stringResource(R.string.capture_type), style = MaterialTheme.typography.titleMedium)
            val subjects = if (tilt) listOf(CardSubject.STANDARD, CardSubject.HOLO, CardSubject.REVERSE_HOLO) else CardSubject.entries
            subjects.chunked(3).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(Spacing.sm)) {
                    row.forEach { type ->
                        val selected = labels.subject == type
                        val shape = MaterialTheme.shapes.medium
                        val border = if (selected) Modifier.border(2.dp, LumifoilTheme.colors.mark, shape) else Modifier
                        Box(
                            Modifier.weight(1f).focusRing(shape).clip(shape).then(border)
                                .background(if (selected) colors.primaryContainer else colors.surfaceContainer)
                                .selectable(selected, role = Role.RadioButton) { labels = labels.select(type) },
                        ) {
                            Column(
                                Modifier.fillMaxWidth().padding(vertical = Spacing.sm), horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(Spacing.xs),
                            ) {
                                PrintDiagram(type)
                                Text(stringResource(type.title), style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center)
                            }
                            if (selected) Icon(
                                painterResource(R.drawable.ic_check), null, Modifier.align(Alignment.TopEnd).padding(6.dp)
                                    .size(18.dp).background(colors.primary, CircleShape).padding(2.dp), tint = colors.onPrimary,
                            )
                        }
                    }
                }
            }
        }
        if (!tilt) labels.part?.let { part ->
            Choices(R.string.capture_part, SplitPart.entries, part, { it.title }) { labels = labels.copy(part = it) }
        }
        if (labels.subject != CardSubject.NO_CARD) {
            Choices(R.string.capture_sleeve, Sleeve.entries, labels.sleeve, { it.title }) { labels = labels.copy(sleeve = it) }
            val holders = if (tilt) listOf(Holder.NONE, Holder.TOP_LOADER) else Holder.entries
            Choices(R.string.capture_holder, holders, labels.holder, { it.title }) { labels = labels.copy(holder = it) }
        }
        if (photo == null) {
            val prev = photos.lastOrNull()
            val note = when {
                tilt -> R.string.tilt_label_note
                labels.subject == CardSubject.NO_CARD -> R.string.capture_empty_note
                labels.part == SplitPart.FIRST -> R.string.capture_first_note
                labels.part == SplitPart.SECOND && prev?.labels?.part == SplitPart.FIRST && prev.pairId == null -> R.string.capture_second_note
                labels.part == SplitPart.SECOND -> R.string.capture_single_note
                else -> R.string.capture_note
            }
            Text(stringResource(note), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        PrimaryButton(
            stringResource(if (photo == null) R.string.scan_variant_done else R.string.copy_save),
            { apply(labels) }, Modifier.fillMaxWidth(), icon = R.drawable.ic_check,
            enabled = !tilt || labels.forBurst(BurstLight.ROOM, false) != null,
        )
    }
}

private val LabelSaver = androidx.compose.runtime.saveable.listSaver<PhotoLabels, String>(
    save = { listOf(it.subject.name, it.sleeve.name, it.holder.name, it.part?.name.orEmpty()) },
    restore = { PhotoLabels(CardSubject.valueOf(it[0]), Sleeve.valueOf(it[1]), Holder.valueOf(it[2]),
        it[3].takeIf(String::isNotEmpty)?.let(SplitPart::valueOf)) },
)

@Composable
private fun <T> Choices(title: Int, options: List<T>, selected: T, label: (T) -> Int, choose: (T) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(12.dp)
    Column(verticalArrangement = Arrangement.spacedBy(Spacing.sm)) {
        Text(stringResource(title), style = MaterialTheme.typography.titleMedium)
        Row(Modifier.selectableGroup().background(colors.surfaceContainer, MaterialTheme.shapes.medium).padding(Spacing.xs)) {
            options.forEach { item ->
                val active = item == selected
                Box(
                    Modifier.weight(1f).heightIn(min = Spacing.touchTarget).focusRing(shape).clip(shape)
                        .background(if (active) colors.primary else colors.surfaceContainer)
                        .selectable(active, role = Role.RadioButton) { choose(item) },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(stringResource(label(item)), textAlign = TextAlign.Center, style = MaterialTheme.typography.labelLarge,
                        color = if (active) colors.onPrimary else colors.onSurface)
                }
            }
        }
    }
}

/** Miniature print diagrams. The foil band is inside the art for holo and outside it for reverse. */
@Composable
private fun PrintDiagram(type: CardSubject) {
    val ink = LumifoilTheme.colors.camera.background
    val paper = LumifoilTheme.colors.camera.content
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val accent = LumifoilTheme.colors.mark
    val foil = LumifoilTheme.colors.foil
    Canvas(Modifier.size(40.dp)) {
        scale(size.width / 40f, pivot = Offset.Zero) {
            val start = Offset(7f, 2f)
            val bounds = Size(26f, 36f)
            val radius = CornerRadius(3f)
            if (type == CardSubject.NO_CARD) {
                drawRoundRect(muted, start, bounds, radius, style = Stroke(2f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(4f, 3f))))
                drawLine(muted, Offset(13f, 27f), Offset(27f, 13f), 2f)
                return@scale
            }
            val split = type == CardSubject.SPLIT
            val full = type == CardSubject.FULL_ART
            val x = if (split) 2f else 7f
            val top = if (split) 7f else 2f
            val rect = Size(40 - 2 * x, 40 - 2 * top)
            val shine = Brush.linearGradient(foil, Offset(8f, 8f), Offset(32f, 20f))
            val base = if (type == CardSubject.REVERSE_HOLO) shine else androidx.compose.ui.graphics.SolidColor(foil[1])
            drawRoundRect(base, Offset(x, top), rect, radius)
            drawRoundRect(ink, Offset(x, top), rect, radius, style = Stroke(1.5f))
            val bottom = if (split || full) 38 - top else 22f
            val y = if (full || split) top + 2 else 8f
            val sky = if (type == CardSubject.HOLO) shine else androidx.compose.ui.graphics.SolidColor(if (full) accent else foil.last())
            drawRect(sky, Offset(x + 2, y), Size(rect.width - 4, bottom - y))
            drawCircle(paper, 3f, Offset(24f, y + 4))
            drawPath(Path().apply {
                moveTo(x + 2, bottom); lineTo(16f, y + 5); lineTo(23f, bottom - 3)
                lineTo(28f, bottom - 8); lineTo(38 - x, bottom); close()
            }, ink)
            if (split) drawLine(paper, Offset(20f, top), Offset(20f, 40 - top), 3f)
            if (!split && !full) {
                drawLine(ink, Offset(10f, 27f), Offset(29f, 27f), 2f)
                drawLine(ink, Offset(10f, 31f), Offset(23f, 31f), 2f)
            }
        }
    }
}
