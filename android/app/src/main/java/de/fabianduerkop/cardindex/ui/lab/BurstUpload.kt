// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import de.fabianduerkop.cardindex.BuildConfig
import de.fabianduerkop.cardindex.data.appContainer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/** The Develop owner provisions only this installation. No credentials in the APK, backups or work requests. */
internal object BurstUpload {
    private const val TAG = "private-lab-bursts"
    private const val LIMIT = 16 * 1024 * 1024
    private val idPattern = Regex("[0-9]{8}-[0-9]{6}-[a-zA-Z0-9._-]{1,160}")
    private fun key(context: Context) = File(context.noBackupFilesDir, "burst-upload.token")
    private fun pauseFile(context: Context) = File(context.noBackupFilesDir, "burst-upload.paused")
    private fun receipt(context: Context, id: String) = File(context.noBackupFilesDir, "burst-sent/$id")
    fun paired(context: Context) = BuildConfig.BUILD_TYPE == "develop" && key(context).isFile
    fun enabled(context: Context) = paired(context) && !pauseFile(context).exists()
    fun credential(context: Context) = if (enabled(context)) pairedCredential(context) else null
    fun pairedCredential(context: Context) = if (paired(context)) {
        key(context).readText().trim().takeIf { it.matches(Regex("[a-zA-Z0-9_-]{43}")) }
    } else null

    fun setEnabled(context: Context, enabled: Boolean) {
        if (!paired(context)) return
        if (enabled) {
            pauseFile(context).delete()
            recover(context)
        } else {
            pauseFile(context).createNewFile()
            WorkManager.getInstance(context).cancelAllWorkByTag(TAG)
        }
    }

    private fun complete(context: Context) = context.getExternalFilesDir(LabViewModel.BURST_DIR)
        ?.listFiles().orEmpty().filter { it.isDirectory && idPattern.matches(it.name) && File(it, "burst.json").isFile }

    fun counts(context: Context): Pair<Int, Int> {
        val folders = complete(context)
        return folders.count { receipt(context, it.name).isFile } to folders.size
    }

    /** Also runs after process death or an upgrade. WorkManager coalesces a concurrent capture by ID. */
    fun recover(context: Context) {
        if (enabled(context)) complete(context).forEach { enqueue(context, it.name) }
    }

    fun enqueue(context: Context, id: String) {
        if (!enabled(context) || !idPattern.matches(id) || receipt(context, id).exists()) return
        val work = OneTimeWorkRequestBuilder<BurstUploadWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf("id" to id)).addTag(TAG).build()
        WorkManager.getInstance(context).enqueueUniqueWork("$TAG-$id", ExistingWorkPolicy.KEEP, work)
    }

    /** Fixed file order, byte for byte identical to ml/burst_sync.py. Never follow paths from a manifest. */
    fun encode(dir: File): ByteArray {
        val names = listOf("burst.json") + (0 until 8).flatMap {
            listOf(BurstRecorder.frameName(it), BurstRecorder.cropName(it))
        }
        val files = names.map { File(dir, it) }
        val size = files.sumOf { it.length() + 4 }
        require(size <= LIMIT && files.all { it.isFile && it.length() > 0 })
        val buffer = ByteArrayOutputStream(size.toInt())
        DataOutputStream(buffer).use { output ->
            for (file in files) {
                output.writeInt(file.length().toInt())
                file.inputStream().use { it.copyTo(output) }
            }
        }
        require(buffer.size().toLong() == size)
        return buffer.toByteArray()
    }

    fun hash(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") {
        (it.toInt() and 255).toString(16).padStart(2, '0')
    }

    fun folder(context: Context, id: String): File? {
        if (!idPattern.matches(id) || receipt(context, id).exists()) return null
        return context.getExternalFilesDir(LabViewModel.BURST_DIR)?.resolve(id)
    }

    fun sent(context: Context, id: String) {
        val file = receipt(context, id)
        file.parentFile?.mkdirs()
        file.createNewFile()
    }
}

class BurstUploadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val context = applicationContext
        val id = inputData.getString("id") ?: return@withContext Result.failure()
        try {
            val token = BurstUpload.credential(context) ?: return@withContext Result.success()
            val dir = BurstUpload.folder(context, id) ?: return@withContext Result.success()
            val bytes = BurstUpload.encode(dir)
            val request = Request.Builder()
                .url("https://bursts.foilark.app/v1/bursts/" + BurstUpload.hash(bytes))
                .header("Authorization", "Bearer $token")
                .put(bytes.toRequestBody("application/octet-stream".toMediaType()))
                .build()
            val client = context.appContainer.httpClient.newBuilder().followRedirects(false)
                .writeTimeout(90, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).build()
            if (isStopped || !BurstUpload.enabled(context)) return@withContext Result.success()
            client.newCall(request).execute().use { response ->
                when (response.code) {
                    201, 204 -> {
                        BurstUpload.sent(context, id)
                        Result.success()
                    }
                    408, 429, in 500..599 -> Result.retry()
                    else -> Result.failure()
                }
            }
        } catch (_: IOException) {
            Result.retry()
        } catch (_: IllegalArgumentException) {
            Result.failure()
        }
    }
}
