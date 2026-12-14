// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.scan

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import de.fabianduerkop.cardindex.recognition.Quad

/**
 * Draws the card guide (dashed) and the detected outline over a frame shown with ContentScale.Fit, so both line up
 * with what is analysed; a dot marks the outline's first corner. Shared by the Scan screen and the lab.
 *
 * [halo] (0 to 1, read only while drawing, so animating it redraws without recomposing) draws a wide light band
 * behind the outline: the brief accent of a valuable hit (#168).
 */
@Composable
fun FrameOverlay(
    frameWidth: Int,
    frameHeight: Int,
    guide: Quad?,
    outline: Quad?,
    outlineColor: Color,
    modifier: Modifier = Modifier,
    guideColor: Color = LumifoilTheme.colors.camera.guide,
    halo: () -> Float = { 0f },
    haloColor: Color = LumifoilTheme.colors.camera.content,
    scanner: Boolean = false,
) {
    val camera = LumifoilTheme.colors.camera
    Canvas(modifier.fillMaxSize()) {
        val fw = frameWidth.toFloat()
        val fh = frameHeight.toFloat()
        val s = minOf(size.width / fw, size.height / fh)
        val ox = (size.width - fw * s) / 2
        val oy = (size.height - fh * s) / 2
        fun map(q: Quad) = q.map { Offset(ox + it.x.toFloat() * s, oy + it.y.toFloat() * s) }
        guide?.let {
            val points = map(it)
            if (scanner) {
                val window = Rect(points[0], points[2])
                val radius = CornerRadius(minOf(14.dp.toPx(), window.width / 8))
                val mask = Path().apply {
                    fillType = PathFillType.EvenOdd
                    addRect(Rect(Offset.Zero, size))
                    addRoundRect(RoundRect(window, radius))
                }
                drawPath(mask, camera.background.copy(alpha = 0.56f))
                drawRoundRect(camera.faint, window.topLeft, window.size, radius, style = Stroke(1.dp.toPx()))
                drawScanCorners(window, if (outline != null && outlineColor != camera.faint) outlineColor else camera.content)
            } else {
                val dash = PathEffect.dashPathEffect(floatArrayOf(18f, 12f))
                drawQuad(points, guideColor, Stroke(width = 2.dp.toPx(), pathEffect = dash))
            }
        }
        outline?.let {
            val pts = map(it)
            val h = halo().coerceIn(0f, 1f)
            if (h > 0f) drawQuad(pts, haloColor.copy(alpha = HALO_ALPHA * h), Stroke(width = 12.dp.toPx()))
            drawQuad(pts, outlineColor, Stroke(width = 3.dp.toPx()))
            if (!scanner) drawCircle(outlineColor, radius = 5.dp.toPx(), center = pts[0])
        }
    }
}

/** The halo at its brightest: clearly there on a dark table, still calm on a bright one. */
private const val HALO_ALPHA = 0.55f

private fun DrawScope.drawQuad(pts: List<Offset>, color: Color, stroke: Stroke) {
    val path = Path().apply {
        moveTo(pts[0].x, pts[0].y)
        pts.drop(1).forEach { lineTo(it.x, it.y) }
        close()
    }
    drawPath(path, color, style = stroke)
}


/** Inset brackets share the detector's exact boundary. Only the lab marks individual corner points. */
internal fun DrawScope.drawScanCorners(window: Rect, color: Color) {
    val r = minOf(14.dp.toPx(), window.width / 8)
    val arm = minOf(33.dp.toPx(), window.width / 4)
    val stroke = Stroke(width = 4.dp.toPx(), cap = StrokeCap.Round)
    listOf(window.topLeft, window.topRight, window.bottomRight, window.bottomLeft).forEachIndexed { index, corner ->
        rotate(index * 90f, pivot = corner) {
            val bracket = Path().apply {
                moveTo(corner.x, corner.y + arm)
                lineTo(corner.x, corner.y + r)
                arcTo(Rect(corner.x, corner.y, corner.x + 2 * r, corner.y + 2 * r), 180f, 90f, false)
                lineTo(corner.x + arm, corner.y)
            }
            drawPath(bracket, color, style = stroke)
        }
    }
}
