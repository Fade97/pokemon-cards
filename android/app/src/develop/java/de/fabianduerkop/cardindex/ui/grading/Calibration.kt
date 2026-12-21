// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.grading

import android.content.Context
import android.graphics.Bitmap
import android.os.Build
import androidx.work.*
import de.fabianduerkop.cardindex.BuildConfig
import de.fabianduerkop.cardindex.data.appContainer
import de.fabianduerkop.cardindex.ui.lab.BurstUpload
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.TimeUnit

internal fun Review.record(): JSONObject = JSONObject().apply {
    put("borders", borders?.let { JSONArray(listOf(it.left, it.right, it.top, it.bottom)) } ?: JSONObject.NULL)
    put("foil", foil.name)
    put("marks", JSONArray().apply {
        for (m in marks) if (m.verdict != Verdict.DISMISS) put(JSONObject()
            .put("x", m.x).put("y", m.y).put("type", m.type.name)
            .put("verdict", m.verdict.name).put("light", m.light))
    })
}

private const val TAG = "grading-calibration"
private val idPattern = Regex("[0-9a-f]{32}")
private fun queue(context: Context) = File(context.noBackupFilesDir, TAG)
private fun pause(context: Context) = File(context.noBackupFilesDir, "$TAG.paused")
internal fun calibrationPaused(context: Context) = pause(context).exists()
internal fun pending(context: Context) = queue(context).listFiles().orEmpty().filter { idPattern.matches(it.name) }

internal fun pauseCalibration(context: Context, paused: Boolean) {
    if (paused) {
        pause(context).createNewFile()
        WorkManager.getInstance(context).cancelAllWorkByTag(TAG)
    } else {
        pause(context).delete()
        resumeCalibration(context)
    }
}

internal fun resumeCalibration(context: Context) {
    if (!BurstUpload.paired(context) || calibrationPaused(context)) return
    for (file in pending(context)) {
        val work = OneTimeWorkRequestBuilder<CalibrationWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf("id" to file.name)).addTag(TAG).build()
        WorkManager.getInstance(context).enqueueUniqueWork("$TAG-${file.name}", ExistingWorkPolicy.KEEP, work)
    }
}

/** Fixed wire order. Only publish a complete file. Only the rectified card and a narrow strip of the mat. */
internal fun saveCalibration(context: Context, sample: String, front: Face, back: Face) {
    require(sample.matches(Regex("[A-Za-z0-9_-]{1,36}")) && front.shots.size == 3 && back.shots.size == 3)
    require((front.shots + back.shots).all { it.image.width == PHOTO_W && it.image.height == PHOTO_H })
    val id = UUID.randomUUID().toString().replace("-", "")
    val doc = JSONObject().put("kind", "grading").put("format", 1).put("id", id).put("sample", sample)
        .put("padding", PAD).put("createdAt", System.currentTimeMillis()).put("app", BuildConfig.VERSION_NAME)
        .put("device", Build.MODEL.take(160)).put("automatic", JSONObject()
            .put("front", checkNotNull(front.automatic).record()).put("back", checkNotNull(back.automatic).record()))
    val manifest = doc.toString().toByteArray()
    require(manifest.size <= 65536)
    val dir = queue(context).apply { mkdirs() }
    val temp = File(dir, "$id.part")
    try {
        RandomAccessFile(temp, "rw").use { file ->
            file.writeInt(manifest.size)
            file.write(manifest)
            for (shot in front.shots + back.shots) {
                val start = file.filePointer
                file.writeInt(0)
                val output = object : java.io.OutputStream() {
                    override fun write(b: Int) = file.write(b)
                    override fun write(b: ByteArray, off: Int, len: Int) = file.write(b, off, len)
                }
                check(shot.image.compress(Bitmap.CompressFormat.JPEG, 97, output))
                val end = file.filePointer
                file.seek(start)
                file.writeInt((end - start - 4).toInt())
                file.seek(end)
            }
            check(file.length() <= 16L * 1024 * 1024)
            file.fd.sync()
        }
        check(temp.renameTo(File(dir, id)))
    } finally {
        temp.delete()
    }
    // A scheduling failure must not cause another copy to be saved. Startup also resumes the queue.
    runCatching { resumeCalibration(context) }
}

class CalibrationWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val ctx = applicationContext
        val id = inputData.getString("id")?.takeIf(idPattern::matches) ?: return@withContext Result.failure()
        val file = File(queue(ctx), id)
        if (!file.isFile || calibrationPaused(ctx)) return@withContext Result.success()
        try {
            val token = BurstUpload.pairedCredential(ctx) ?: return@withContext Result.failure()
            val digest = MessageDigest.getInstance("SHA-256")
            DigestInputStream(file.inputStream(), digest).use { stream ->
                val buffer = ByteArray(65536)
                while (stream.read(buffer) >= 0) Unit
            }
            val hash = digest.digest().joinToString("") { (it.toInt() and 255).toString(16).padStart(2, '0') }
            val request = Request.Builder().url("https://bursts.foilark.app/v1/grading/$hash")
                .header("Authorization", "Bearer $token")
                .put(file.asRequestBody("application/octet-stream".toMediaType())).build()
            val client = ctx.appContainer.httpClient.newBuilder().followRedirects(false)
                .writeTimeout(120, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).build()
            if (isStopped || calibrationPaused(ctx)) return@withContext Result.success()
            client.newCall(request).execute().use {
                when (it.code) {
                    201, 204 -> if (file.delete()) Result.success() else Result.retry()
                    408, 429, in 500..599 -> Result.retry()
                    else -> Result.failure()
                }
            }
        } catch (_: IOException) {
            Result.retry()
        }
    }
}
