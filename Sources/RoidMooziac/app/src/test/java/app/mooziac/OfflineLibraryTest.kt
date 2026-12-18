package app.mooziac

import app.mooziac.core.data.MooziacTrack
import app.mooziac.core.data.NowPlayingTheme
import app.mooziac.core.data.ThemeSettings
import app.mooziac.core.library.DownloadOrder
import app.mooziac.core.library.DownloadedAudio
import app.mooziac.core.library.isDownloadFolder
import app.mooziac.core.library.sortedSongs
import org.junit.Assert.*
import org.junit.Test

class OfflineLibraryTest {
    private fun song(id: Int, title: String, artist: String, duration: Int) = DownloadedAudio(
        MooziacTrack("local:$id", title, artist, durationSec = duration,
            isLocal = true, localUri = "content://media/external/audio/media/$id"),
        bytes = 1024L, added = id.toLong(), filename = "$title.m4a",
    )

    private val first = song(1, "Moon", "zebra", 241)
    private val second = song(2, "air", "River", 180)
    private val third = song(3, "Moon", "Amber", 205)
    private val songs = listOf(first, second, third)

    @Test fun fullArtworkIsTheFallbackAndSavedThemesArePreserved() {
        assertEquals(NowPlayingTheme.FULL_ARTWORK, ThemeSettings().nowPlayingTheme)
        assertEquals(NowPlayingTheme.FULL_ARTWORK, NowPlayingTheme.fromId(null))
        assertEquals(NowPlayingTheme.FULL_ARTWORK, NowPlayingTheme.fromId("unknown"))
        NowPlayingTheme.entries.forEach { assertEquals(it, NowPlayingTheme.fromId(it.id)) }
    }

    @Test fun onlyDirectChildrenOfTheDownloadFolderAreEligible() {
        assertTrue(isDownloadFolder("Music/Mooziac/", null))
        for (path in listOf(null, "Music/", "Music/Mooziac/Other/", "Music/Mooziac2/", "DCIM/Mooziac/")) {
            assertFalse(isDownloadFolder(path, null))
        }
        val folder = "/storage/emulated/0/Music/Mooziac"
        assertTrue(isDownloadFolder("$folder/track.mp3", folder))
        assertFalse(isDownloadFolder("$folder/sub/track.mp3", folder))
        assertFalse(isDownloadFolder("${folder}2/track.mp3", folder))
        assertFalse(isDownloadFolder("/storage/emulated/10/Music/Mooziac/track.mp3", folder))
    }

    @Test fun deletionRequiresTheSameLocalFileAfterConfirmation() {
        assertTrue(first.matchesFile(first.copy(track = first.track.copy(isLiked = true))))
        assertFalse(first.matchesFile(null))
        assertFalse(first.matchesFile(third))
        assertFalse(first.matchesFile(first.copy(track = first.track.copy(isLocal = false))))
        assertFalse(first.matchesFile(first.copy(track = first.track.copy(localUri = "content://other/1"))))
        assertFalse(first.matchesFile(first.copy(filename = "replacement.m4a")))
        assertFalse(first.matchesFile(first.copy(added = 1000)))
        assertFalse(first.matchesFile(first.copy(bytes = 42)))
    }

    @Test fun searchByArtistOrTitleKeepsDistinctFiles() {
        assertEquals(listOf(third.track, first.track), songs.sortedSongs(" mOon ", DownloadOrder.RECENT))
        assertEquals(listOf(second.track), songs.sortedSongs("RIV", DownloadOrder.ARTIST))
        assertTrue(songs.sortedSongs("missing", DownloadOrder.TITLE).isEmpty())
    }

    @Test fun sortOrdersPreserveTrackIdentity() {
        assertEquals(listOf(third.track, second.track, first.track), songs.sortedSongs("", DownloadOrder.RECENT))
        assertEquals(listOf(second.track, first.track, third.track), songs.sortedSongs("", DownloadOrder.TITLE))
        assertEquals(listOf(third.track, second.track, first.track), songs.sortedSongs("", DownloadOrder.ARTIST))
        assertEquals(listOf(first.track, third.track, second.track), songs.sortedSongs("", DownloadOrder.DURATION))
    }
}
