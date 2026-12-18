package app.mooziac

import app.mooziac.core.youtube.findMoodArtwork
import app.mooziac.core.youtube.withMoodTiles
import app.mooziac.innertube.models.BrowseEndpoint
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.pages.HomePage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class MoodArtworkTest {
    private fun category(key: String) = BrowseItem(BrowseEndpoint("category", key), key)

    @Test fun mergingDuplicateCategoriesKeepsTheExistingCoverOrFillsTheMissingOne() {
        val existing = HomePage.Section("Moods & genres", null, null, null,
            listOf(category("focus"), category("sleep").copy(thumbnail = "moon.jpg")))
        val merged = withMoodTiles(listOf(existing), listOf(
            category("focus").copy(thumbnail = "work.jpg"), category("sleep")))
        assertEquals(listOf("work.jpg", "moon.jpg"), merged.single().items.map { it.thumbnail })
    }

    @Test fun findsCoverInsideNestedGroupsEvenWhenSiblingsAreEmptyOrBroken() = runBlocking {
        val visited = mutableListOf<String>()
        val cover = findMoodArtwork(category("root").browseEndpoint) {
            visited.add(it.params!!)
            when (it.params) {
                "root" -> listOf(category("empty"), category("broken"), category("genres"))
                "empty" -> emptyList()
                "broken" -> error("Unavailable")
                "genres" -> listOf(category("root"), category("mixes"))
                else -> listOf(SongItem("song", "Song", emptyList(), thumbnail = "cover.jpg"))
            }
        }
        assertEquals("cover.jpg", cover)
        assertEquals(listOf("root", "empty", "broken", "genres", "mixes"), visited)
    }

    @Test fun prefersAnExistingCoverOverOpeningMorePages() = runBlocking {
        var calls = 0
        val cover = findMoodArtwork(category("root").browseEndpoint) {
            calls++
            listOf(category("blank"), category("mix").copy(thumbnail = "mix.jpg"))
        }
        assertEquals("mix.jpg", cover)
        assertEquals(1, calls)
    }

    @Test fun stopsOnCyclesAndHonorsCancellation() = runBlocking {
        var calls = 0
        assertNull(findMoodArtwork(category("loop").browseEndpoint) {
            calls++
            listOf(category("loop"))
        })
        assertEquals(1, calls)
        val result = runCatching { findMoodArtwork(category("cancel").browseEndpoint) { throw CancellationException() } }
        assertTrue(result.exceptionOrNull() is CancellationException)
    }
}
