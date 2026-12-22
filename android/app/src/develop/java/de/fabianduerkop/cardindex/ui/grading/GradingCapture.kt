// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Paint
import androidx.camera.core.ImageProxy
import de.fabianduerkop.cardindex.recognition.*
import org.opencv.android.OpenCVLoader
import kotlin.math.abs
import kotlin.math.roundToInt

internal class Unusable(val reason: Problem) : Exception()
internal sealed interface CaptureResult
internal data class Shot(
    val image: Bitmap, val signature: DoubleArray, val limitedDetail: Boolean = false,
) : CaptureResult

/** Stays on the device until this shot is accepted or discarded. */
internal data class OutlineCheck(val source: Bitmap, val corners: Quad, val reason: Problem) : CaptureResult
// Include 4 nominal mm of the mat on each side. Analysis coordinates still start at the card.
internal const val PAD = 80
internal const val PHOTO_W = W + 2 * PAD
internal const val PHOTO_H = H + 2 * PAD
internal fun Bitmap.frame() = Frame(IntArray(W * H).also { getPixels(it, 0, W, PAD, PAD, W, H) })

/** The detector works at 640 px. Fit each edge again on the original, excluding rounded corners. */
private fun Bitmap.refine(q: Quad): Quad {
    val lines = List(4) { i ->
        val a = q[i]
        val tangent = q[(i + 1) % 4] - a
        val normal = Pt(-tangent.y, tangent.x) / tangent.norm()
        val reach = (tangent.norm() * .018).roundToInt()
        val picks = mutableListOf<Pair<Double, Double>>()
        for (sample in 8..92) {
            val t = sample / 100.0
            val base = a + tangent * t
            fun color(distance: Int): Int {
                val p = base + normal * distance.toDouble()
                return getPixel(p.x.roundToInt().coerceIn(0, width - 1), p.y.roundToInt().coerceIn(0, height - 1))
            }
            val outside = color(-reach)
            // A plain dark mat separates a real silhouette from the printed frame.
            if (luma(outside) > 105) continue
            val d = (-reach + 2..reach - 3).firstOrNull {
                contrast(outside, color(it + 2)) > 28 && contrast(outside, color(it + 3)) > 28 &&
                    contrast(color(it - 2), color(it + 2)) > 22
            } ?: continue
            val peak = (d - 1..d + 3).maxBy { contrast(color(it - 1), color(it + 1)) }
            picks += t to peak.toDouble()
        }
        if (picks.size < 48) throw Unusable(Problem.OUTLINE)
        // Median slope and intercept are insensitive to a few nicked or reflective samples.
        val slopes = mutableListOf<Double>()
        for ((t, d) in picks) for ((u, e) in picks) if (u - t > .25) slopes += (e - d) / (u - t)
        val slope = slopes.sorted()[slopes.size / 2]
        val intercepts = picks.map { (t, d) -> d - slope * t }.sorted()
        val offset = intercepts[intercepts.size / 2]
        // A fixed pixel tolerance rejected the same foil edge more often at higher resolutions.
        val tolerance = (tangent.norm() * .003).coerceIn(2.5, 6.0)
        val inliers = picks.filter { (t, d) -> abs(d - slope * t - offset) <= tolerance }
        if (inliers.size < 48 || inliers.last().first - inliers.first().first < .55) throw Unusable(Problem.OUTLINE)
        (a + normal * offset) to (tangent + normal * slope)
    }
    return intersectAll(lines)?.takeIf { it.looksLikeCard(1.09, 10.0) } ?: throw Unusable(Problem.OUTLINE)
}

private fun ImageProxy.decode(): Bitmap {
    if (format != ImageFormat.JPEG) return toBitmap()
    val buffer = planes[0].buffer
    val bytes = ByteArray(buffer.remaining())
    buffer.get(bytes)
    val opts = BitmapFactory.Options().apply {
        inSampleSize = 1
        while (maxOf(width, height) / inSampleSize > 4200) inSampleSize *= 2
    }
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts) ?: throw Unusable(Problem.CAMERA)
}

/** The caller closes the proxy. The original bitmap is only retained for manual recovery. */
internal fun capture(image: ImageProxy): CaptureResult {
    val source = image.decode()
    var retained = false
    try {
        val result = capture(source, image.imageInfo.rotationDegrees)
        retained = result is OutlineCheck && result.source === source
        return result
    } finally {
        if (!retained) source.recycle()
    }
}

internal fun capture(source: Bitmap, rotationDegrees: Int): CaptureResult {
    check(OpenCVLoader.initLocal())
    val bgr = RecognitionEngine.toBgr(source)
    val q = try {
        CardDetector.detect(bgr)?.quad
    } finally {
        bgr.release()
    }
    val rotation = Matrix().apply { setRotate(rotationDegrees.toFloat()) }
    try {
        if (q == null) throw Unusable(Problem.OUTLINE)
        if (!q.looksLikeCard(1.15, 16.0)) throw Unusable(Problem.PERSPECTIVE)
        val refined = source.refine(q)
        val direction = refined[3] - refined[0]
        val vector = floatArrayOf(direction.x.toFloat(), direction.y.toFloat())
        rotation.mapVectors(vector)
        if (abs(vector[1]) < abs(vector[0])) {
            // Some camera JPEGs already have upright pixels. Show the proposed orientation
            // for confirmation rather than silently flipping a card or discarding the shot.
            rotation.setRotate(if (source.height >= source.width) 0f else 90f)
            throw Unusable(Problem.ROTATION)
        }
        return rectifyShot(source, if (vector[1] < 0) refined.roll(2) else refined)
    } catch (e: Unusable) {
        if (e.reason !in listOf(Problem.OUTLINE, Problem.PERSPECTIVE, Problem.MARGIN, Problem.RESOLUTION, Problem.ROTATION)) throw e
        // Rotate only the recovery view. A normal shot gets a single perspective warp.
        val photo = Bitmap.createBitmap(source, 0, 0, source.width, source.height, rotation, false)
        val bounds = android.graphics.RectF(0f, 0f, source.width.toFloat(), source.height.toFloat())
        rotation.mapRect(bounds)
        val corners = q?.map { point ->
            val xy = floatArrayOf(point.x.toFloat(), point.y.toFloat())
            rotation.mapPoints(xy)
            Pt((xy[0] - bounds.left).toDouble(), (xy[1] - bounds.top).toDouble())
        }?.ordered()?.takeIf { points ->
            points.looksLikeCard() && points[3].y > points[0].y &&
                points.all { it.x in 0.0..photo.width.toDouble() && it.y in 0.0..photo.height.toDouble() }
        } ?: CardDetector.centerCropFallback(photo.width, photo.height)
        return OutlineCheck(photo, corners, e.reason)
    }
}

/** Both paths require a plausible card, genuine surrounding pixels and sufficient image detail. */
internal fun rectifyShot(source: Bitmap, corners: Quad): Shot {
    if (!corners.looksLikeCard(1.15, 16.0)) throw Unusable(Problem.PERSPECTIVE)
    val (w, h) = corners.widthHeight()
    // 10 samples per nominal mm is the minimum for a preview. Flag below-target detail explicitly.
    if (w < W / 2 || h < H / 2) throw Unusable(Problem.RESOLUTION)
    val src = FloatArray(8) { i ->
        val p = corners[i / 2]
        (if (i % 2 == 0) p.x else p.y).toFloat()
    }
    val dst = floatArrayOf(0f, 0f, W.toFloat(), 0f, W.toFloat(), H.toFloat(), 0f, H.toFloat())
    val matrix = Matrix()
    if (!matrix.setPolyToPoly(src, 0, dst, 0, 4)) throw Unusable(Problem.OUTLINE)
    matrix.postTranslate(PAD.toFloat(), PAD.toFloat())
    val inverse = Matrix()
    if (!matrix.invert(inverse)) throw Unusable(Problem.OUTLINE)
    val right = PHOTO_W.toFloat()
    val bottom = PHOTO_H.toFloat()
    val bounds = floatArrayOf(0f, 0f, right, 0f, right, bottom, 0f, bottom)
    inverse.mapPoints(bounds)
    if (bounds.indices.any { i ->
            val extent = if (i % 2 == 0) source.width else source.height
            bounds[i] !in 1f..(extent - 1f)
        }) throw Unusable(Problem.MARGIN)
    val target = Bitmap.createBitmap(PHOTO_W, PHOTO_H, Bitmap.Config.ARGB_8888)
    Canvas(target).drawBitmap(source, matrix, Paint(Paint.FILTER_BITMAP_FLAG))
    val frame = target.frame()
    frame.quality()?.let { throw Unusable(it) }
    return Shot(target, frame.signature(), limitedDetail = w < W || h < H)
}
