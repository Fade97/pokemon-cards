// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import de.fabianduerkop.cardindex.recognition.Pt

/** The four handles denote intersections of straight edges, just outside rounded corners. */
@Composable
internal fun OutlinePane(session: GradingSession, pending: OutlineCheck) {
    val photo = pending.source
    var corners by remember(pending) { mutableStateOf(pending.corners) }
    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("Check card outline", style = MaterialTheme.typography.titleLarge)
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            val ratio = photo.width.toFloat() / photo.height
            val width = minOf(maxWidth, maxHeight * ratio)
            Box(Modifier.align(androidx.compose.ui.Alignment.Center).size(width, width / ratio)) {
                Image(photo.asImageBitmap(), "Captured card", Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
                Canvas(Modifier.fillMaxSize().pointerInput(pending, session.busy) {
                    if (session.busy) return@pointerInput
                    val sx = size.width.toDouble() / photo.width
                    val sy = size.height.toDouble() / photo.height
                    var active = 0
                    detectDragGestures(onDragStart = { start ->
                        active = corners.indices.minBy { i ->
                            val p = corners[i]
                            (Offset((p.x * sx).toFloat(), (p.y * sy).toFloat()) - start).getDistanceSquared()
                        }
                    }) { change, delta ->
                        change.consume()
                        val p = corners[active]
                        corners = corners.toMutableList().apply {
                            this[active] = Pt(
                                (p.x + delta.x / sx).coerceIn(0.0, photo.width.toDouble()),
                                (p.y + delta.y / sy).coerceIn(0.0, photo.height.toDouble()),
                            )
                        }
                    }
                }) {
                    val points = corners.map {
                        Offset(it.x.toFloat() * size.width / photo.width, it.y.toFloat() * size.height / photo.height)
                    }
                    for (i in points.indices) {
                        val to = points[(i + 1) % 4]
                        drawLine(Color.Black, points[i], to, 3.dp.toPx())
                        drawLine(Color.Cyan, points[i], to, 1.dp.toPx())
                        drawCircle(Color.Black, 10.dp.toPx(), points[i], style = Stroke(4.dp.toPx()))
                        drawCircle(Color.Cyan, 10.dp.toPx(), points[i], style = Stroke(2.dp.toPx()))
                    }
                }
            }
        }
        Column(Modifier.weight(.65f, fill = false).verticalScroll(rememberScrollState())) {
            Text((session.problem ?: pending.reason).hint(), color = MaterialTheme.colorScheme.error)
            Text("Drag the circles until the lines follow the outer edges. Leave the rounded corners inside the lines.")
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(onClick = session::retakeOutline, enabled = !session.busy) { Text("Retake") }
            Button(onClick = { session.useOutline(corners) }, enabled = !session.busy, modifier = Modifier.weight(1f)) {
                Text(if (session.busy) "Checking…" else "Use photo")
            }
        }
    }
}
