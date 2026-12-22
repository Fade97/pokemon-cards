// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalInspectionMode
import androidx.test.ext.junit.runners.AndroidJUnit4
import coil3.ColorImage
import coil3.annotation.ExperimentalCoilApi
import coil3.compose.AsyncImagePreviewHandler
import coil3.compose.LocalAsyncImagePreviewHandler
import de.fabianduerkop.cardindex.data.db.CardEntity
import de.fabianduerkop.cardindex.data.db.CardSetEntity
import de.fabianduerkop.cardindex.data.db.CopyWithCard
import de.fabianduerkop.cardindex.data.db.OwnedCopyEntity
import de.fabianduerkop.cardindex.data.images.OwnPhotos
import de.fabianduerkop.cardindex.model.Region
import de.fabianduerkop.cardindex.ui.theme.LumifoilTheme
import java.io.File
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "w400dp-h800dp")
@OptIn(ExperimentalCoilApi::class)
class OwnedThumbnailsTest {
    private val set = CardSetEntity("base", "Base", "Series", "en", 10, Region.INTERNATIONAL)
    private val card = CardEntity("base-1", set.id, "1", "One", "en", null, null, "https://cards/1")

    // Record the actual Coil requests from the two row composables without reading files or contacting the CDN.
    private fun thumbnails(preferOwn: Boolean, print: CardEntity = card): List<Any> {
        val photos = OwnPhotos(setOf("a", "b"), preferOwn) { File("$it.jpg") }
        val row = LibraryRow(print, 10, 3, null, null, emptyList(), set.name, photos.of("b"))
        val requests = mutableListOf<Any>()
        val handler = AsyncImagePreviewHandler { request ->
            requests.add(request.data)
            ColorImage()
        }
        Robolectric.buildActivity(ComponentActivity::class.java).use { controller ->
            controller.setup().get().setContent {
                CompositionLocalProvider(LocalInspectionMode provides true, LocalAsyncImagePreviewHandler provides handler) {
                    LumifoilTheme {
                        Column {
                            LibraryEntry(row, onClick = {}, preferOwnPhoto = photos.preferOwn)
                            for (uuid in listOf("a", "b", "no-photo")) {
                                val copy = OwnedCopyEntity(
                                    uuid = uuid, cardId = print.id, cardLanguage = print.language, createdAt = Instant.EPOCH,
                                )
                                CopyRow(CopyWithCard(copy, print, set), emptyList(), showCard = true, photos = photos, onClick = {})
                            }
                        }
                    }
                }
            }
            shadowOf(Looper.getMainLooper()).idle()
        }
        return requests
    }

    @Test
    fun preferredPhotosFollowThePrintAndIndividualCopies() {
        assertEquals(listOf(File("b.jpg"), File("a.jpg"), File("b.jpg"), "https://cards/1/low.webp"), thumbnails(true))
    }

    @Test
    fun catalogWinsByDefaultAndMissingArtworkFallsBackToPhotos() {
        assertEquals(List(4) { "https://cards/1/low.webp" }, thumbnails(false))
        assertEquals(listOf(File("b.jpg"), File("a.jpg"), File("b.jpg")), thumbnails(false, card.copy(imageUrl = null)))
    }
}
