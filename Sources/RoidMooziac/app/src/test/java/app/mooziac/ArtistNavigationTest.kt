package app.mooziac

import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.toMooziacTrack
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.ui.screens.artistDetail
import app.mooziac.ui.screens.artistForNavigation
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class ArtistNavigationTest {
    private fun artist(name: String) = ArtistItem("artist-id", name, "cover.jpg",
        shuffleEndpoint = null, radioEndpoint = null)

    @Test fun playerUsesTheFirstCreditedArtistWithoutSearching() = runBlocking {
        val track = SongItem("song", "Title", listOf(Artist("First", "UC1"), Artist("Guest", "UC2")),
            thumbnail = "").toMooziacTrack()
        val detail = track.artistForNavigation()!!.artistDetail { error("Unexpected name lookup") }!!
        assertEquals("First, Guest", track.artist)
        assertEquals("UC1", detail.id)
        assertEquals("First", detail.title)
        assertTrue(detail.isArtist)
        assertFalse(detail.isAlbum)
    }

    @Test fun nameLookupPreservesCommasAndSkipsUnrelatedResults() = runBlocking {
        val track = MooziacTrack("local", "Title", "First, The Artist", isLocal = true)
        val detail = track.artistForNavigation()!!.artistDetail { query ->
            assertEquals("First, The Artist", query)
            listOf(artist("Different"), artist("First, the Artist"))
        }
        assertEquals("First, the Artist", detail?.title)
        assertEquals("cover.jpg", detail?.artworkUrl)
    }

    @Test fun savedCollaborationsCanOpenTheLeadArtist() = runBlocking {
        val track = MooziacTrack("song", "Title", "Lead, Guest")
        val detail = track.artistForNavigation()!!.artistDetail { query ->
            if (query == "Lead") listOf(artist("Lead")) else emptyList()
        }
        assertEquals("Lead", detail?.title)
    }

    @Test fun missingCreditsAndUnmatchedNamesDoNotOpenAnUnrelatedArtist() = runBlocking {
        for (name in listOf("", "Unknown artist", "YouTube Music", "YouTube")) {
            assertNull(MooziacTrack("song", "Title", name).artistForNavigation())
        }
        assertNull(Artist("Missing", "").artistDetail { listOf(artist("Other")) })
    }
}
