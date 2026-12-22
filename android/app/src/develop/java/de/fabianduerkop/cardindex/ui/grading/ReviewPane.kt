// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import kotlin.math.floor
import kotlin.math.roundToInt

internal val Foil.label get() = when (this) {
    Foil.UNKNOWN -> "Unsure"
    Foil.STANDARD -> "Standard"
    Foil.HOLO -> "Holo"
    Foil.REVERSE -> "Reverse holo"
    Foil.FULL -> "Full foil"
}
internal val Defect.label get() = when (this) {
    Defect.LINE -> "Scratch"
    Defect.CORNER -> "Corner"
    Defect.EDGE -> "Edge"
    Defect.SURFACE -> "Surface"
}
internal val Verdict.label get() = when (this) {
    Verdict.CHECK -> "Check"
    Verdict.DISMISS -> "Dismiss"
    Verdict.LIGHT -> "Minor"
    Verdict.CLEAR -> "Visible"
    Verdict.SEVERE -> "Major"
}
internal fun Mark.location() = "${x * 100 / W}% across, ${y * 100 / H}% down"
@Composable
internal fun CenteringSummary(borders: Borders?) {
    if (borders == null) {
        Text("No consistent border detected")
        return
    }
    fun share(value: Double) = "%.1f / %.1f".format(value, 100 - value)
    Text("Left / right   ${share(borders.leftPercent)}     ·     Top / bottom   ${share(borders.topPercent)}")
    val axes = when {
        borders.horizontalScale != 1.0 && borders.verticalScale != 1.0 -> "both axes"
        borders.horizontalScale != 1.0 -> "left / right"
        borders.verticalScale != 1.0 -> "top / bottom"
        else -> return
    }
    Text("TAG adjustment · $axes · experimental on phone photos", style = MaterialTheme.typography.bodySmall)
}

private val middle = Offset(W / 2f, H / 2f)
private data class Lens(val at: Offset = middle, val zoom: Float = 1f) {
    fun move(point: Offset, scale: Float) = if (scale <= 1f) Lens() else Lens(
        Offset(
            point.x.coerceIn(-PAD.toFloat(), (W + PAD).toFloat()),
            point.y.coerceIn(-PAD.toFloat(), (H + PAD).toFloat()),
        ),
        scale.coerceIn(1f, 16f),
    )
}

@Composable
private fun Inspector(
    face: Face, light: Int, lens: Lens, focus: (Lens) -> Unit, selected: Int, guides: Boolean,
    onMark: (Int, Int) -> Unit, modifier: Modifier,
) {
    val bitmap = face.shots[light].image
    val image = remember(bitmap) { bitmap.asImageBitmap() }
    val review = checkNotNull(face.review)
    val latest by rememberUpdatedState(lens)
    val mark by rememberUpdatedState(onMark)
    Canvas(modifier.clipToBounds().pointerInput(Unit) {
        detectTransformGestures { centroid, pan, zoom, _ ->
            val old = latest
            val base = minOf(size.width.toFloat() / PHOTO_W, size.height.toFloat() / PHOTO_H)
            val delta = centroid - Offset(size.width / 2f, size.height / 2f)
            val z = (old.zoom * zoom).coerceIn(1f, 16f)
            focus(old.move(old.at + delta / (base * old.zoom) - (delta + pan) / (base * z), z))
        }
    }.pointerInput(Unit) {
        detectTapGestures(onLongPress = { tap ->
            val old = latest
            val scale = minOf(size.width.toFloat() / PHOTO_W, size.height.toFloat() / PHOTO_H) * old.zoom
            val p = old.at + (tap - Offset(size.width / 2f, size.height / 2f)) / scale
            if (p.x >= -PAD && p.x < W + PAD && p.y >= -PAD && p.y < H + PAD) {
                mark(floor(p.x).toInt(), floor(p.y).toInt())
            }
        })
    }) {
        val scale = minOf(size.width / PHOTO_W, size.height / PHOTO_H) * lens.zoom
        val origin = center - lens.at * scale
        withTransform({
            translate(origin.x, origin.y)
            scale(scale, scale, Offset.Zero)
        }) {
            drawImage(image, topLeft = Offset(-PAD.toFloat(), -PAD.toFloat()))
            val b = review.borders
            if (guides && b != null) {
                val stroke = 1.dp.toPx() / scale
                for (x in listOf(b.left, W - b.right)) {
                    drawLine(Color.Cyan, Offset(x.toFloat(), 0f), Offset(x.toFloat(), H.toFloat()), stroke)
                }
                for (y in listOf(b.top, H - b.bottom)) {
                    drawLine(Color.Cyan, Offset(0f, y.toFloat()), Offset(W.toFloat(), y.toFloat()), stroke)
                }
            }
            review.marks.forEachIndexed { index, m ->
                if (m.verdict != Verdict.DISMISS || index == selected) {
                    val colour = if (index == selected) Color.Yellow else Color(0xFFFF5050)
                    val point = Offset(m.x.toFloat(), m.y.toFloat())
                    val radius = (if (index == selected) 17.dp else 10.dp).toPx() / scale
                    drawCircle(Color.Black, radius, point, style = Stroke(3.dp.toPx() / scale))
                    drawCircle(colour, radius, point, style = Stroke(1.5.dp.toPx() / scale))
                }
            }
        }
    }
}

@Composable
private fun <T> Choices(items: List<T>, selected: T?, label: (T) -> String, choose: (T) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (item in items) FilterChip(item == selected, { choose(item) }, { Text(label(item)) })
    }
}

@Composable
internal fun ReviewPane(session: GradingSession) {
    val face = session.current
    val review = checkNotNull(face.review)
    val auto = checkNotNull(face.automatic)
    val front = session.stage == Stage.FRONT
    var light by remember { mutableIntStateOf(0) }
    var lens by remember { mutableStateOf(Lens()) }
    var guides by remember { mutableStateOf(true) }
    var selected by remember { mutableIntStateOf(-1) }
    var edge by remember { mutableStateOf(Edge.LEFT) }
    var checked by remember(review) { mutableStateOf(review.reviewed) }
    var retry by remember { mutableStateOf(false) }
    fun focus(x: Int, y: Int) { lens = Lens(Offset(x.toFloat(), y.toFloat()), 6f) }
    fun select(index: Int) {
        selected = index
        val m = review.marks[index]
        light = m.light
        focus(m.x, m.y)
        guides = false
    }
    fun update(mark: Mark) {
        session.edit(review.copy(marks = review.marks.toMutableList().apply { set(selected, mark) }))
    }
    if (retry) AlertDialog(
        onDismissRequest = { retry = false },
        title = { Text(if (front) "Restart both sides?" else "Retake the back?") },
        text = { Text("This discards the affected photos and marks.") },
        confirmButton = { TextButton(onClick = session::retry) { Text("Retake") } },
        dismissButton = { TextButton(onClick = { retry = false }) { Text("Cancel") } },
    )
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { Choices(lights, lights[light], { it }) { light = lights.indexOf(it) } }
            TextButton(onClick = { lens = Lens(); selected = -1 }) { Text("Fit") }
        }
        Inspector(face, light, lens, { lens = it }, selected, guides, { x, y ->
            selected = review.marks.size
            session.edit(review.copy(marks = review.marks + Mark(x, y, Defect.SURFACE, light = light)))
            guides = false
            focus(x, y)
        }, Modifier.fillMaxWidth().weight(1f))
        Column(Modifier.fillMaxWidth().weight(1.12f).verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("${session.stage.label} inspection", style = MaterialTheme.typography.titleLarge)
            Text("Pinch to zoom. Hold a spot to add a mark. Check all four corners and compare the three lights.",
                style = MaterialTheme.typography.bodyMedium)
            val corners = listOf("Top left", "Top right", "Bottom left", "Bottom right")
            Choices(corners, null, { it }) {
                val index = corners.indexOf(it)
                focus(if (index % 2 == 0) 65 else W - 65, if (index < 2) 65 else H - 65)
                selected = -1
                guides = false
            }
            val pending = review.marks.count { it.verdict == Verdict.CHECK }
            Text("Possible marks · $pending to check", style = MaterialTheme.typography.titleMedium)
            Text("Check for chips, lifted layers and scratches. Dismiss artwork, reflections and duplicate marks.",
                style = MaterialTheme.typography.bodySmall)
            if (review.marks.isNotEmpty()) {
                Choices(review.marks.indices.toList(), selected, {
                    val m = review.marks[it]
                    "${it + 1} · ${m.type.label} · ${m.verdict.label}"
                }, ::select)
                val m = review.marks.getOrNull(selected)
                if (m != null) {
                    Text("Mark ${selected + 1} · ${m.location()}")
                    Choices(Defect.entries, m.type, { it.label }) { update(m.copy(type = it)) }
                    Choices(Verdict.entries, m.verdict, { it.label }) { update(m.copy(verdict = it)) }
                }
            }

            HorizontalDivider()
            Text("Centering", style = MaterialTheme.typography.titleMedium)
            CenteringSummary(review.borders)
            Text("Match the cyan lines to the inner edges of the printed border. Leave borderless cards unrated.",
                style = MaterialTheme.typography.bodySmall)
            Row(Modifier.horizontalScroll(rememberScrollState())) {
                TextButton(onClick = {
                    guides = !guides
                    lens = Lens()
                    selected = -1
                }) { Text(if (guides) "Hide guides" else "Check guides") }
                TextButton(onClick = { session.edit(review.copy(borders = null)) }) { Text("No border") }
                TextButton(onClick = {
                    session.edit(review.copy(borders = auto.borders))
                    lens = Lens()
                }) { Text("Reset") }
            }
            if (guides) {
                val b = review.borders
                if (b == null) {
                    OutlinedButton(onClick = { session.edit(review.copy(borders = Borders(50, 50, 50, 50))) }) {
                        Text("Place guides manually")
                    }
                } else {
                    Choices(Edge.entries, edge, { it.name.lowercase() }) {
                        edge = it
                        when (it) {
                            Edge.LEFT -> focus(60, H / 2)
                            Edge.RIGHT -> focus(W - 60, H / 2)
                            Edge.TOP -> focus(W / 2, 60)
                            Edge.BOTTOM -> focus(W / 2, H - 60)
                        }
                    }
                    val distance = b[edge]
                    fun move(v: Int) = session.edit(review.copy(borders = b.adjusted(edge, v.coerceIn(1, 180))))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = { move(distance - 1) }) { Text("−1") }
                        Slider(distance.toFloat(), { move(it.roundToInt()) }, Modifier.weight(1f), valueRange = 1f..180f)
                        TextButton(onClick = { move(distance + 1) }) { Text("+1") }
                        Text("$distance px")
                    }
                }
            }
            if (front) {
                HorizontalDivider()
                Text(if (auto.foil == Foil.UNKNOWN) "Finish · inconclusive" else "Possible finish · ${auto.foil.label}",
                    style = MaterialTheme.typography.titleMedium)
                Text("Compare the artwork and text box. Full-art layouts and glare can mislead this check.",
                    style = MaterialTheme.typography.bodySmall)
                Choices(Foil.entries, review.foil, { it.label }) { session.edit(review.copy(foil = it)) }
            }
            if (pending > 0) {
                OutlinedButton(onClick = { select(review.marks.indexOfFirst { it.verdict == Verdict.CHECK }) },
                    modifier = Modifier.fillMaxWidth()) { Text("Inspect next mark") }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(checked, onCheckedChange = { checked = it })
                Text("I checked the borders, corners, edges and surface under all three lights.")
            }
            Button(onClick = session::accept, enabled = checked && pending == 0, modifier = Modifier.fillMaxWidth()) {
                Text(if (front && session.back.review == null) "Confirm front and turn over" else "Confirm and show report")
            }
            TextButton(onClick = { retry = true }) { Text("Retake photos") }
        }
    }
}
