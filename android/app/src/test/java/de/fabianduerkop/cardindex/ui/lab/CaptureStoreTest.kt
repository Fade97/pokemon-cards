// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.lab

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptureStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val dir get() = File(folder.root, "lab-captures")
    private val store get() = CaptureStore(dir)
    private val image get() = File(folder.root, "input.jpg").apply { writeText("entire original frame") }
    private val first = PhotoLabels(CardSubject.SPLIT, Sleeve.DOUBLE, Holder.TOP_LOADER, SplitPart.FIRST)

    @Test fun allCombinationsRoundTripIncludingBackgroundAndTogether() {
        val samples = listOf(PhotoLabels(CardSubject.NO_CARD)) +
            CardSubject.entries.filterNot { it == CardSubject.NO_CARD }.flatMap { subject ->
                val parts = if (subject == CardSubject.SPLIT) SplitPart.entries else listOf(null)
                parts.flatMap { part -> Sleeve.entries.flatMap { sleeve ->
                    Holder.entries.map { holder -> PhotoLabels(subject, sleeve, holder, part) }
                } }
            }
        assertEquals(85, samples.size)
        samples.forEachIndexed { index, labels -> store.add(image, labels, gallery = index % 2 == 0) }
        val loaded = store.load()
        assertEquals(samples, loaded.map { it.labels })
        assertEquals(samples.size, loaded.distinctBy { it.id }.size)
        loaded.forEachIndexed { i, photo ->
            assertEquals(i % 2 == 0, photo.gallery)
            assertEquals("entire original frame", photo.image.readText())
        }
        val json = JSONObject(File(dir, "session.json").readText()).getJSONArray("photos")
        assertEquals("no_card", json.getJSONObject(0).getString("subject"))
        assertFalse(json.getJSONObject(0).has("part"))
        for ((holder, key) in listOf(Holder.GRADING_CASE to "grading_case", Holder.BINDER to "binder")) {
            val labels = first.copy(part = SplitPart.TOGETHER, holder = holder)
            val row = json.getJSONObject(samples.indexOf(labels))
            assertEquals("together", row.getString("part"))
            assertEquals(key, row.getString("holder"))
            assertEquals("double", row.getString("sleeve"))
        }
        assertNull(loaded.last().pairId)
    }

    @Test fun emptyFrameClearsProtectionAndHalves() {
        assertEquals(PhotoLabels(CardSubject.NO_CARD), first.select(CardSubject.NO_CARD))
        assertEquals(PhotoLabels(CardSubject.SPLIT, part = SplitPart.FIRST),
            first.select(CardSubject.NO_CARD).select(CardSubject.SPLIT))
        assertEquals(PhotoLabels(CardSubject.HOLO, Sleeve.DOUBLE, Holder.TOP_LOADER), first.select(CardSubject.HOLO))
        assertThrows(IllegalArgumentException::class.java) { PhotoLabels(CardSubject.NO_CARD, Sleeve.SINGLE) }
        assertThrows(IllegalArgumentException::class.java) { PhotoLabels(CardSubject.SPLIT) }
    }

    @Test fun undoSecondRestoresFirstAndAllowsReplacement() {
        val a = store.add(image, first, false).single()
        val b = store.add(image, first.next(), true).last()
        assertEquals(first, b.labels.next())
        assertEquals(listOf(a.id, a.id), store.load().map { it.pairId })
        assertEquals(listOf(a), store.undo(b.id))
        assertFalse(b.image.exists())
        assertTrue(a.image.exists())
        val replacement = store.add(image, first.next(), false).last()
        assertEquals(a.id, replacement.pairId)
        assertNotEquals(b.id, replacement.id)
    }

    @Test fun editingProtectionPreservesThePairButChangingSubjectUnlinksBoth() {
        val a = store.add(image, first, false).single()
        val b = store.add(image, first.next(), false).last()
        val original = a.image.readBytes()
        store.edit(a.id, first.copy(holder = Holder.GRADING_CASE))
        assertTrue(store.load().all { it.pairId == a.id })
        store.edit(a.id, PhotoLabels(CardSubject.NO_CARD))
        val loaded = store.load()
        assertTrue(loaded.all { it.pairId == null })
        assertEquals(b.labels, loaded.last().labels)
        assertArrayEquals(original, loaded.first().image.readBytes())
    }

    @Test fun unrelatedPhotosAndTogetherNeverPairWithASecondHalf() {
        store.add(image, first, false)
        store.add(image, PhotoLabels(), false)
        store.add(image, first.next(), false)
        store.add(image, first.copy(part = SplitPart.TOGETHER), true)
        store.add(image, first.next(), true)
        assertTrue(store.load().all { it.pairId == null })
    }

    @Test fun invalidInputAndOutdatedUndoLeaveHistoryAlone() {
        val a = store.add(image, first, false).single()
        val expected = store.add(image, first.next(), false)
        assertThrows(IllegalStateException::class.java) { store.undo(a.id) }
        assertThrows(IllegalStateException::class.java) { store.add(folder.newFile(), first, true) }
        assertEquals(expected, store.load())
        assertEquals(2, dir.listFiles()!!.count { it.extension == "jpg" })
    }
}
