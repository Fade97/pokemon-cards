// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.data.backup

import android.database.SQLException
import androidx.room.withTransaction
import de.fabianduerkop.cardindex.data.db.CardIndexDatabase
import de.fabianduerkop.cardindex.data.db.CollectionCopyCrossRef
import de.fabianduerkop.cardindex.data.db.CollectionEntity
import de.fabianduerkop.cardindex.data.db.OwnedCopyEntity
import de.fabianduerkop.cardindex.model.CollectionKind
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.time.Clock
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What an import changed. Importing the same file again adds and updates nothing. */
data class ImportResult(
    val copiesAdded: Int = 0,
    val copiesUpdated: Int = 0,
    val copiesUnchanged: Int = 0,
    /** Copies of cards neither the backup nor this phone's catalog has; left out instead of failing the import. */
    val copiesSkipped: Int = 0,
    val collectionsAdded: Int = 0,
    val collectionsUpdated: Int = 0,
    val alertsAdded: Int = 0,
    /** Alerts this phone already has (same uuid); they keep their local state. */
    val alertsUnchanged: Int = 0,
    /** Alerts on cards neither the backup nor this phone's catalog has; left out like such copies. */
    val alertsSkipped: Int = 0,
    /** Wishlist entries (#134) added; a print that is already on the wishlist is left as it is. */
    val wantedAdded: Int = 0,
    /** Wishlist entries on cards neither the backup nor this phone's catalog has; left out like such copies. */
    val wantedSkipped: Int = 0,
) {
    val hasAlerts: Boolean get() = alertsAdded + alertsUnchanged + alertsSkipped > 0
}

internal data class ImportFile(val data: BackupData, val names: Map<String, List<String>> = emptyMap())
internal data class ImportPreview(val file: ImportFile, val result: ImportResult)
private class RollbackPreview(val result: ImportResult) : RuntimeException()

enum class BackupFileType { JSON, CSV }

/**
 * Free JSON and CSV backup (#13, ADR 0006). Rows are matched by uuid, never by the local row id, so an import is
 * idempotent and can merge a backup into a collection that changed since. A copy or collection in the file replaces
 * the local one when the file's `updatedAt` is not older and the content differs; otherwise the local one stays.
 * Memberships are merged as a union: an import adds copies to collections but never takes them out.
 *
 * Wishlist entries (JSON only, #134) are added like alerts: by new uuid, and only for a print not wanted yet.
 *
 * Price alerts (JSON only) are added when their uuid is new and left alone when it exists: the app can't edit an
 * alert, only its armed/notified state changes, and the phone's own state is the one its checks rely on.
 * [onAlertsImported] runs after an import that added alerts, so their daily check gets scheduled.
 */
class BackupRepository(
    private val db: CardIndexDatabase,
    private val clock: Clock = Clock.systemUTC(),
    private val onAlertsImported: suspend () -> Unit = {},
) {
    private val catalog = db.catalogDao()
    private val copies = db.copyDao()
    private val collections = db.collectionDao()
    private val alerts = db.priceAlertDao()
    private val wishlist = db.wishlistDao()

    suspend fun snapshot(): BackupData = db.withTransaction {
        val custom = collections.allCustom()
        BackupData(
            sets = catalog.backupSets(),
            cards = catalog.backupCards(),
            copies = copies.all(),
            collections = custom,
            memberships = collections.membershipUuids().groupBy({ it.collectionUuid }, { it.copyUuid }),
            alerts = alerts.all(),
            wanted = wishlist.all(),
        )
    }

    suspend fun export(type: BackupFileType, out: OutputStream) {
        val data = snapshot()
        val text = when (type) {
            BackupFileType.JSON -> BackupJson.write(data, clock.instant())
            BackupFileType.CSV -> BackupCsv.write(data)
        }
        withContext(Dispatchers.IO) { out.bufferedWriter(Charsets.UTF_8).use { it.write(text) } }
    }

    /**
     * Reads a JSON or CSV backup (told apart by content, since SAF names and MIME types are unreliable). A file over
     * [MAX_IMPORT_BYTES] is refused before it is read into memory (#127).
     */
    private suspend fun parse(input: InputStream): ImportFile = withContext(Dispatchers.IO) {
        val text = input.use { readCapped(it) }
        if (text.trimStart('\uFEFF', ' ', '\n', '\r', '\t').startsWith("{")) {
            ImportFile(BackupJson.read(text))
        } else {
            val csv = BackupCsv.read(text, clock.instant())
            ImportFile(csv.data, csv.collectionNames)
        }
    }

    suspend fun import(input: InputStream): ImportResult = applyImport(parse(input))

    internal suspend fun applyImport(file: ImportFile): ImportResult = import(file.data, file.names)

    /** Run the actual merge inside a transaction that always rolls back. Never schedule alerts in a preview.
     * Keep the parsed input so confirmation applies the exact file reviewed even if its URI changes. */
    internal suspend fun preview(input: InputStream): ImportPreview {
        val file = parse(input)
        return try {
            importInTransaction(file.data, file.names, preview = true)
            error("Preview did not roll back")
        } catch (done: RollbackPreview) {
            ImportPreview(file, done.result)
        } catch (e: SQLException) {
            throw BackupFormatException("Backup does not fit this app's data: ${e.message}", e)
        }
    }

    suspend fun import(data: BackupData, collectionNamesByCopy: Map<String, List<String>> = emptyMap()): ImportResult {
        // The transaction rolls back on a rejected row, so a damaged file leaves the data as it was (#127).
        val result = try {
            importInTransaction(data, collectionNamesByCopy)
        } catch (e: SQLException) {
            throw BackupFormatException("Backup doesn't fit this app's data: ${e.message}", e)
        }
        if (result.alertsAdded > 0) onAlertsImported()
        return result
    }

    private suspend fun importInTransaction(data: BackupData, collectionNamesByCopy: Map<String, List<String>>, preview: Boolean = false): ImportResult =
        db.withTransaction {
            // Catalog rows only fill gaps: a language pack's data wins over a backup's copy of it.
            catalog.insertSetsIfMissing(data.sets)
            catalog.insertCardsIfMissing(data.cards)

            var result = ImportResult()
            for (copy in data.copies) {
                if (!catalog.hasCard(copy.cardId, copy.cardLanguage)) {
                    result = result.copy(copiesSkipped = result.copiesSkipped + 1)
                    continue
                }
                val local = copies.byUuid(copy.uuid)
                result = when {
                    local == null -> {
                        copies.insert(copy.copy(id = 0))
                        result.copy(copiesAdded = result.copiesAdded + 1)
                    }
                    copy.updatedAt >= local.updatedAt && !copy.sameContentAs(local) -> {
                        copies.update(copy.copy(id = local.id, createdAt = local.createdAt, updatedAt = merged(copy.updatedAt, local.updatedAt)))
                        result.copy(copiesUpdated = result.copiesUpdated + 1)
                    }
                    else -> result.copy(copiesUnchanged = result.copiesUnchanged + 1)
                }
            }

            val collectionIds = mutableMapOf<String, Long>()
            for (collection in data.collections) {
                val local = collections.byUuid(collection.uuid)
                when {
                    local == null -> {
                        collectionIds[collection.uuid] = collections.insert(collection.copy(id = 0, kind = CollectionKind.CUSTOM))
                        result = result.copy(collectionsAdded = result.collectionsAdded + 1)
                    }
                    else -> {
                        collectionIds[collection.uuid] = local.id
                        val changed = local.name != collection.name || local.description != collection.description ||
                            local.coverCopyUuid != collection.coverCopyUuid
                        if (collection.updatedAt >= local.updatedAt && changed) {
                            collections.update(
                                local.copy(
                                    name = collection.name,
                                    description = collection.description,
                                    coverCopyUuid = collection.coverCopyUuid,
                                    updatedAt = merged(collection.updatedAt, local.updatedAt),
                                ),
                            )
                            result = result.copy(collectionsUpdated = result.collectionsUpdated + 1)
                        }
                    }
                }
            }
            for ((collectionUuid, copyUuids) in data.memberships) {
                val collectionId = collectionIds[collectionUuid] ?: continue
                for (copyUuid in copyUuids) {
                    val copyId = copies.byUuid(copyUuid)?.id ?: continue
                    collections.addCopy(CollectionCopyCrossRef(collectionId, copyId))
                }
            }

            // CSV names its collections: reuse a custom collection of that name, or create it.
            if (collectionNamesByCopy.isNotEmpty()) {
                val byName = collections.allCustom().associateBy { it.name.lowercase() }.toMutableMap()
                for ((copyUuid, names) in collectionNamesByCopy) {
                    val copyId = copies.byUuid(copyUuid)?.id ?: continue
                    for (name in names) {
                        val id = byName[name.lowercase()]?.id ?: run {
                            val created = CollectionEntity(name = name, kind = CollectionKind.CUSTOM, updatedAt = clock.instant())
                            result = result.copy(collectionsAdded = result.collectionsAdded + 1)
                            created.copy(id = collections.insert(created)).also { byName[name.lowercase()] = it }.id
                        }
                        collections.addCopy(CollectionCopyCrossRef(id, copyId))
                    }
                }
            }

            // Same rule as copies: an alert on a card nobody knows is skipped, not stored without its card.
            for (alert in data.alerts) {
                result = when {
                    !catalog.hasCard(alert.cardId, alert.cardLanguage) -> result.copy(alertsSkipped = result.alertsSkipped + 1)
                    alerts.byUuid(alert.uuid) == null -> {
                        alerts.upsert(alert)
                        result.copy(alertsAdded = result.alertsAdded + 1)
                    }
                    else -> result.copy(alertsUnchanged = result.alertsUnchanged + 1)
                }
            }

            // Wishlist entries are added by uuid; the same print already wanted (another uuid) stays as it is.
            for (wanted in data.wanted) {
                result = when {
                    !catalog.hasCard(wanted.cardId, wanted.cardLanguage) -> result.copy(wantedSkipped = result.wantedSkipped + 1)
                    wishlist.byUuid(wanted.uuid) == null && wishlist.insert(wanted.copy(id = 0)) != -1L ->
                        result.copy(wantedAdded = result.wantedAdded + 1)
                    else -> result
                }
            }
            if (preview) throw RollbackPreview(result)
            result
        }

    /**
     * The updatedAt of a row the import changed: the file's when it is newer; when both are equal (a backup edited in
     * a spreadsheet keeps the old timestamp) now, so the change still counts as the latest one for sync.
     */
    private fun merged(fromFile: Instant, local: Instant): Instant = if (fromFile > local) fromFile else clock.instant()

    private fun OwnedCopyEntity.sameContentAs(other: OwnedCopyEntity): Boolean =
        copy(id = 0, createdAt = Instant.EPOCH, updatedAt = Instant.EPOCH) ==
            other.copy(id = 0, createdAt = Instant.EPOCH, updatedAt = Instant.EPOCH)

    companion object {
        /** Far above any real collection (10,000 copies export to about 5 MB of JSON), far below what fills memory. */
        const val MAX_IMPORT_BYTES = 50 * 1024 * 1024

        internal fun readCapped(input: InputStream, max: Int = MAX_IMPORT_BYTES): String {
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                if (out.size() + n > max) throw BackupFormatException("File is larger than ${max / (1024 * 1024)} MB")
                out.write(buffer, 0, n)
            }
            return out.toString(Charsets.UTF_8.name())
        }
    }
}
