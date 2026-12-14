// SPDX-License-Identifier: GPL-3.0-or-later
package de.fabianduerkop.cardindex.ui.collections

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import de.fabianduerkop.cardindex.data.settings.AppSettings
import de.fabianduerkop.cardindex.data.settings.Appearance
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** Stored view names stay compatible with the original manager (#164). */
@RunWith(AndroidJUnit4::class)
class CollectionsViewTest {
    @Test
    fun legacyViewNamesStillOpenTheCorrespondingLibraryPage() {
        assertEquals(LibraryPage.COLLECTIONS, libraryPageFor(CollectionsView.fromStored("BINDERS")))
        assertEquals(LibraryPage.SAVED, libraryPageFor(CollectionsView.fromStored("WISHLIST")))
        assertEquals(LibraryPage.OWNED, libraryPageFor(CollectionsView.fromStored("OWNED")))
    }

    @Test
    fun appearanceSurvivesRestart() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val settings = AppSettings(context)
        assertEquals(Appearance.SYSTEM, settings.appearance)
        settings.appearance = Appearance.DARK
        assertEquals(Appearance.DARK, AppSettings(context).appearance)
        settings.appearance = Appearance.SYSTEM
    }

    @Test
    fun aStoredNameRestoresItsView() {
        CollectionsView.entries.forEach { assertEquals(it, CollectionsView.fromStored(it.name)) }
    }

    @Test
    fun nothingOrAnUnknownNameMeansSets() {
        assertEquals(CollectionsView.SETS, CollectionsView.fromStored(null))
        assertEquals(CollectionsView.SETS, CollectionsView.fromStored(""))
        // A view a later version dropped, or a different case.
        assertEquals(CollectionsView.SETS, CollectionsView.fromStored("TRADES"))
        assertEquals(CollectionsView.SETS, CollectionsView.fromStored("binders"))
    }

    @Test
    fun theChosenViewSurvivesANewSettingsInstance() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val settings = AppSettings(context)
        assertNull(settings.collectionsView)

        settings.collectionsView = CollectionsView.WISHLIST.name
        // A new instance reads the same SharedPreferences, as after an app restart.
        assertEquals(CollectionsView.WISHLIST, CollectionsView.fromStored(AppSettings(context).collectionsView))

        settings.collectionsView = null
        assertNull(AppSettings(context).collectionsView)
    }
}
