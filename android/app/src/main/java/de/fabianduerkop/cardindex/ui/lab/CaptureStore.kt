// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import android.util.AtomicFile
import de.fabianduerkop.cardindex.R
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.util.UUID

internal enum class CardSubject(val title: Int) {
    NO_CARD(R.string.capture_empty), STANDARD(R.string.capture_standard), HOLO(R.string.finish_holo),
    REVERSE_HOLO(R.string.finish_reverse_holo), FULL_ART(R.string.capture_full), SPLIT(R.string.capture_split),
}

internal enum class Sleeve(val title: Int) {
    NONE(R.string.capture_none), SINGLE(R.string.capture_single), DOUBLE(R.string.capture_double),
}

internal enum class Holder(val title: Int) {
    NONE(R.string.capture_none), TOP_LOADER(R.string.capture_toploader),
    GRADING_CASE(R.string.capture_case), BINDER(R.string.capture_binder),
}

internal enum class SplitPart(val title: Int) {
    FIRST(R.string.capture_first), SECOND(R.string.capture_second), TOGETHER(R.string.capture_together),
}

internal data class PhotoLabels(
    val subject: CardSubject = CardSubject.STANDARD,
    val sleeve: Sleeve = Sleeve.NONE,
    val holder: Holder = Holder.NONE,
    val part: SplitPart? = null,
) {
    init {
        require((subject == CardSubject.SPLIT) == (part != null))
        require(subject != CardSubject.NO_CARD || (sleeve == Sleeve.NONE && holder == Holder.NONE))
    }

    fun select(type: CardSubject): PhotoLabels = when (type) {
        subject -> this
        CardSubject.NO_CARD -> PhotoLabels(type)
        CardSubject.SPLIT -> copy(subject = type, part = SplitPart.FIRST)
        else -> copy(subject = type, part = null)
    }

    fun next(): PhotoLabels = when (part) {
        SplitPart.FIRST -> copy(part = SplitPart.SECOND)
        SplitPart.SECOND -> copy(part = SplitPart.FIRST)
        else -> this
    }
}

internal data class LabPhoto(
    val id: String,
    val image: File,
    val createdAt: String,
    val gallery: Boolean,
    val labels: PhotoLabels,
    val pairId: String? = null,
) {
    fun json(): JSONObject = JSONObject()
        .put("id", id).put("file", image.name).put("createdAt", createdAt)
        .put("source", if (gallery) "gallery" else "camera")
        .put("subject", labels.subject.name.lowercase())
        .put("sleeve", labels.sleeve.name.lowercase()).put("holder", labels.holder.name.lowercase())
        .put("part", labels.part?.name?.lowercase()).put("pairId", pairId)
}

/**
 * A local, pullable dataset. Commit the JPEG before referencing it and atomically replace the
 * manifest, including both sides of any changed pair. Never rewrite an image on a label edit.
 */
internal class CaptureStore(private val dir: File) {
    private val index = File(dir, "session.json")
    private val manifest = AtomicFile(index)

    fun load(): List<LabPhoto> = synchronized(lock) {
        check(dir.isDirectory || dir.mkdirs())
        if (!index.exists()) return emptyList()
        val root = JSONObject(manifest.readFully().toString(Charsets.UTF_8))
        check(root.getInt("format") == 1)
        val rows = root.getJSONArray("photos")
        return List(rows.length()) { index ->
            val row = rows.getJSONObject(index)
            val id = UUID.fromString(row.getString("id")).toString()
            LabPhoto(
                id, File(dir, "$id.jpg"), row.getString("createdAt"), row.getString("source") == "gallery",
                PhotoLabels(
                    CardSubject.valueOf(row.getString("subject").uppercase()),
                    Sleeve.valueOf(row.getString("sleeve").uppercase()),
                    Holder.valueOf(row.getString("holder").uppercase()),
                    row.optString("part").takeIf { it.isNotEmpty() }?.let { SplitPart.valueOf(it.uppercase()) },
                ),
                row.optString("pairId").takeIf { it.isNotEmpty() },
            )
        }
    }

    private fun commit(photos: List<LabPhoto>): List<LabPhoto> {
        val json = JSONObject().put("format", 1).put("photos", JSONArray(photos.map { it.json() }))
        val stream = manifest.startWrite()
        try {
            stream.write(json.toString().toByteArray())
            manifest.finishWrite(stream)
        } catch (e: Exception) {
            manifest.failWrite(stream)
            throw e
        }
        return photos
    }

    fun add(file: File, labels: PhotoLabels, gallery: Boolean): List<LabPhoto> = synchronized(lock) {
        val photos = load()
        val id = UUID.randomUUID().toString()
        val target = File(dir, "$id.jpg")
        check(file.length() > 0)
        // Only a preceding, unpaired first half can be a counterpart. Never guess across other cards.
        val first = photos.lastOrNull()?.takeIf {
            labels.part == SplitPart.SECOND && it.labels.part == SplitPart.FIRST && it.pairId == null
        }
        val prior = if (first == null) photos else photos.dropLast(1) + first.copy(pairId = first.id)
        try {
            file.copyTo(target)
            commit(prior + LabPhoto(id, target, Instant.now().toString(), gallery, labels, first?.id))
        } catch (e: Exception) {
            target.delete()
            throw e
        }
    }

    fun edit(id: String, labels: PhotoLabels): List<LabPhoto> = synchronized(lock) {
        val photos = load()
        val old = photos.single { it.id == id }
        val unlink = old.pairId?.takeIf { labels.part != old.labels.part }
        commit(photos.map {
            val item = if (unlink != null && it.pairId == unlink) it.copy(pairId = null) else it
            if (item.id == id) item.copy(labels = labels) else item
        })
    }

    fun undo(id: String): List<LabPhoto> = synchronized(lock) {
        val photos = load()
        val last = photos.last()
        check(last.id == id)
        val remaining = photos.dropLast(1).map {
            if (last.pairId != null && it.pairId == last.pairId) it.copy(pairId = null) else it
        }
        commit(remaining)
        if (last.image.exists() && !last.image.delete()) {
            commit(photos)
            error("Cannot remove photo")
        }
        remaining
    }

    private companion object {
        // A camera callback can finish while the Lab is being reopened.
        val lock = Any()
    }
}
