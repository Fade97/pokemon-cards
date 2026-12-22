// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.content.Context
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.view.LifecycleCameraController
import androidx.compose.runtime.*
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import de.fabianduerkop.cardindex.recognition.Quad
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.Executor

internal enum class Stage { FRONT, BACK, RESULT, QUEUED }

internal data class Face(
    val shots: List<Shot> = emptyList(),
    val automatic: Review? = null,
    val review: Review? = automatic,
)

/** Only explicitly completed calibration examples leave the inspection screen. */
internal class GradingSession : ViewModel() {
    var calibration by mutableStateOf(false)
    var sample by mutableStateOf(newSample())
        private set
    var saveFailed by mutableStateOf(false)
        private set
    private fun newSample() = java.util.UUID.randomUUID().toString().take(10)

    var stage by mutableStateOf(Stage.FRONT)
        private set
    var front by mutableStateOf(Face())
        private set
    var back by mutableStateOf(Face())
        private set
    var busy by mutableStateOf(false)
        private set
    var problem by mutableStateOf<Problem?>(null)
        private set

    var outline by mutableStateOf<OutlineCheck?>(null)
        private set

    var profile by mutableStateOf<CenteringProfile?>(null)
        private set
    private var latest: CenteringProfile? = null

    fun offerProfile(value: CenteringProfile) {
        if (value.revision < (latest?.revision ?: 0)) return
        latest = value
        // Never change a card while its photos are being taken or reviewed.
        if (front.shots.isEmpty() && !busy && outline == null) profile = value
    }

    var current: Face
        get() = if (stage == Stage.FRONT) front else back
        private set(value) { if (stage == Stage.FRONT) front = value else back = value }

    fun showStage(value: Stage) {
        if (busy) return
        stage = value
        problem = null
    }

    fun reset() {
        if (busy) return
        front = Face()
        back = Face()
        profile = latest
        sample = newSample()
        saveFailed = false
        showStage(Stage.FRONT)
    }

    fun retry() {
        if (busy) return
        // Replacing the front starts a new pair, never reuse the previous card's back.
        if (stage == Stage.FRONT) reset() else back = Face()
        problem = null
    }

    fun undo() {
        if (busy) return
        current = Face(current.shots.dropLast(1))
        problem = null
    }

    fun edit(review: Review) {
        current = current.copy(review = review.copy(reviewed = false))
    }

    fun accept() {
        if (busy || calibration) return
        val review = current.review ?: return
        if (review.marks.any { it.verdict == Verdict.CHECK }) return
        current = current.copy(review = review.copy(reviewed = true))
        when {
            stage == Stage.FRONT && back.review?.reviewed != true -> showStage(Stage.BACK)
            else -> showStage(Stage.RESULT)
        }
    }

    fun submit(context: Context) {
        if (busy || !calibration || current.shots.size != 3) return
        if (stage == Stage.FRONT) {
            showStage(Stage.BACK)
            return
        }
        val app = context.applicationContext
        val code = sample
        val a = front
        val b = back
        busy = true
        saveFailed = false
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { saveCalibration(app, code, a, b) }
                stage = Stage.QUEUED
                front = Face()
                back = Face()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                saveFailed = true
            } finally {
                busy = false
            }
        }
    }

    fun shoot(camera: LifecycleCameraController, main: Executor) {
        if (busy || current.shots.size >= 3 || stage == Stage.RESULT) return
        if (stage == Stage.FRONT && front.shots.isEmpty()) profile = latest
        if (profile == null || outline != null) return
        busy = true
        problem = null
        try {
            camera.takePicture(main, object : ImageCapture.OnImageCapturedCallback() {
                override fun onError(exception: ImageCaptureException) = failed()
                override fun onCaptureSuccess(image: androidx.camera.core.ImageProxy) {
                    process { capture(image) }.invokeOnCompletion { image.close() }
                }
            })
        } catch (_: RuntimeException) {
            failed()
        }
    }

    fun retakeOutline() {
        if (busy) return
        outline = null
        problem = null
    }

    fun useOutline(corners: Quad) {
        val pending = outline ?: return
        if (busy) return
        busy = true
        problem = null
        process { rectifyShot(pending.source, corners) }
    }

    private fun process(read: () -> CaptureResult) = viewModelScope.launch {
        try {
            val result = withContext(Dispatchers.Default) { read() }
            if (result is OutlineCheck) {
                outline = result
                return@launch
            }
            val shot = result as Shot
            val before = current.shots
            val isFront = stage == Stage.FRONT
            val correction = checkNotNull(profile)
            for (other in before) {
                compareShots(other.signature, shot.signature)?.let { throw Unusable(it) }
            }
            if (!isFront && before.isEmpty() &&
                compareShots(front.shots.first().signature, shot.signature) != Problem.DIFFERENT) {
                throw Unusable(Problem.TURN)
            }
            val shots = before + shot
            val review = if (shots.size < 3) null else withContext(Dispatchers.Default) {
                val analysis = inspect(shots.map { it.image.frame() }, isFront)
                analysis.copy(borders = correction.applyTo(analysis.borders, isFront))
            }
            outline = null
            current = Face(shots, review)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Unusable) {
            problem = e.reason
        } catch (_: Exception) {
            problem = Problem.PROCESSING
        } catch (_: UnsatisfiedLinkError) {
            problem = Problem.PROCESSING
        } finally {
            busy = false
        }
    }

    private fun failed() {
        busy = false
        problem = Problem.CAMERA
    }
}
