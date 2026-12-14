// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import android.util.Log
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.view.LifecycleCameraController
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import de.fabianduerkop.cardindex.R
import de.fabianduerkop.cardindex.data.images.decodeScaled
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class CaptureViewModel(private val app: Application) : AndroidViewModel(app) {
    private val store by lazy { CaptureStore(File(checkNotNull(app.getExternalFilesDir(null)), "lab-captures")) }
    var photos by mutableStateOf<List<LabPhoto>>(emptyList())
        private set
    var labels by mutableStateOf(PhotoLabels())
        private set
    var selected by mutableStateOf<File?>(null)
        private set
    var busy by mutableStateOf(false)
        private set
    var loadFailed by mutableStateOf(false)
        private set
    val notices = MutableSharedFlow<Int>(extraBufferCapacity = 1)

    init {
        work(R.string.capture_load_error) {
            photos = withContext(Dispatchers.IO) { store.load() }
            photos.lastOrNull()?.let { labels = it.labels.next() }
        }
    }

    private fun work(error: Int = R.string.capture_failed, block: suspend () -> Unit) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w("CaptureLab", "Photo operation failed", e)
                loadFailed = error == R.string.capture_load_error
                notices.tryEmit(error)
            } finally {
                busy = false
            }
        }
    }

    fun selectLabels(value: PhotoLabels) {
        if (!busy) labels = value
    }

    fun edit(photo: LabPhoto, value: PhotoLabels) = work {
        photos = withContext(Dispatchers.IO) { store.edit(photo.id, value) }
        if (photos.last().id == photo.id && labels == photo.labels.next()) labels = value.next()
    }

    fun undo() = work {
        val last = photos.last()
        photos = withContext(Dispatchers.IO) { store.undo(last.id) }
        if (labels == last.labels.next()) labels = last.labels
        notices.tryEmit(R.string.capture_undone)
    }

    private fun temp() = File(app.cacheDir, "lab-${UUID.randomUUID()}.jpg")

    fun pick(uri: Uri) = work(R.string.capture_bad_photo) {
        val file = temp()
        try {
            withContext(Dispatchers.IO) {
                val bitmap = decodeScaled(app.contentResolver, uri, 4096)
                try {
                    file.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 96, it)) }
                } finally {
                    bitmap.recycle()
                }
            }
            discard()
            selected = file
        } finally {
            if (selected != file) file.delete()
        }
    }

    fun discard() {
        selected?.delete()
        selected = null
    }

    fun capture(controller: LifecycleCameraController?) {
        if (busy || loadFailed) return
        val snapshot = labels
        val picked = selected
        if (picked != null) {
            save(picked, snapshot, gallery = true)
            return
        }
        if (controller == null) return
        val file = temp()
        busy = true
        try {
            controller.takePicture(
                ImageCapture.OutputFileOptions.Builder(file).build(),
                ContextCompat.getMainExecutor(app),
                object : ImageCapture.OnImageSavedCallback {
                    override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                        busy = false
                        save(file, snapshot, gallery = false)
                    }
                    override fun onError(exception: ImageCaptureException) = cameraError(file)
                },
            )
        } catch (_: IllegalStateException) {
            cameraError(file)
        }
    }

    private fun cameraError(file: File) {
        file.delete()
        busy = false
        notices.tryEmit(R.string.capture_unavailable)
    }

    private fun save(file: File, snapshot: PhotoLabels, gallery: Boolean) = work {
        try {
            photos = withContext(Dispatchers.IO) { store.add(file, snapshot, gallery) }
            labels = snapshot.next()
            if (gallery) discard()
            notices.tryEmit(when {
                snapshot.part == SplitPart.FIRST -> R.string.capture_next
                photos.last().pairId != null -> R.string.capture_paired
                else -> R.string.capture_saved
            })
        } finally {
            if (!gallery) file.delete()
        }
    }

    override fun onCleared() = discard()
}
