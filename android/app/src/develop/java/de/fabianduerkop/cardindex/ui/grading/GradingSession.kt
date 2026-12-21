// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.view.LifecycleCameraController
import androidx.compose.runtime.*
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.Executor

internal enum class Stage { FRONT, BACK, RESULT }

internal data class Face(
    val shots: List<Shot> = emptyList(),
    val automatic: Review? = null,
    val review: Review? = automatic,
)

/** Only this navigation entry owns the captures. Nothing goes to disk or into the collection. */
internal class GradingSession : ViewModel() {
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
        val review = current.review ?: return
        if (review.marks.any { it.verdict == Verdict.CHECK }) return
        current = current.copy(review = review.copy(reviewed = true))
        showStage(if (stage == Stage.FRONT && back.review?.reviewed != true) Stage.BACK else Stage.RESULT)
    }

    fun shoot(camera: LifecycleCameraController, main: Executor) {
        if (busy || current.shots.size >= 3 || stage == Stage.RESULT) return
        busy = true
        problem = null
        try {
            camera.takePicture(main, object : ImageCapture.OnImageCapturedCallback() {
                override fun onError(exception: ImageCaptureException) = failed()
                override fun onCaptureSuccess(image: androidx.camera.core.ImageProxy) {
                    viewModelScope.launch {
                        try {
                            val before = current.shots
                            val isFront = stage == Stage.FRONT
                            val next = withContext(Dispatchers.Default) {
                                val shot = capture(image)
                                for (other in before) {
                                    compareShots(other.signature, shot.signature)?.let { throw Unusable(it) }
                                }
                                if (!isFront && before.isEmpty() &&
                                    compareShots(front.shots.first().signature, shot.signature) != Problem.DIFFERENT) {
                                    throw Unusable(Problem.TURN)
                                }
                                val shots = before + shot
                                val analysis = if (shots.size < 3) null else inspect(shots.map { it.image.frame() }, isFront)
                                Face(shots, analysis)
                            }
                            current = next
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
                    }.invokeOnCompletion { image.close() }
                }
            })
        } catch (_: RuntimeException) {
            failed()
        }
    }

    private fun failed() {
        busy = false
        problem = Problem.CAMERA
    }
}
