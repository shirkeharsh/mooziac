package app.mooziac.innertube.pages

import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.response.BrowseResponse
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AlbumPageTest {
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }
    private val album = AlbumItem(
        browseId = "MPREb_test", playlistId = "OLAK_test", title = "Album",
        artists = listOf(Artist("Artist", null)), thumbnail = "cover",
    )
    private val row = """
        {"musicResponsiveListItemRenderer":{
            "playlistItemData":{"videoId":"song-one"},
            "flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"One"}]}}}]
        }}
    """

    private fun response(fields: String): BrowseResponse =
        json.decodeFromString(BrowseResponse.serializer(), """{"responseContext":{},$fields}""")

    @Test fun inlineTracksWithoutTimingOrVideoTypeUseAlbumMetadata() {
        val data = response("""
            "contents":{"twoColumnBrowseResultsRenderer":{"secondaryContents":{"sectionListRenderer":{
                "contents":[{},{"musicShelfRenderer":{"contents":[$row]}}]
            }}}}
        """)
        val song = AlbumPage.getSongs(data, album).single()
        assertEquals("song-one", song.id)
        assertEquals("One", song.title)
        assertEquals("Artist", song.artists.single().name)
        assertEquals("cover", song.thumbnail)
        assertNull(song.duration)
    }

    @Test fun singleColumnPlaylistSkipsUnavailableRowsAndFindsContinuation() {
        val data = response("""
            "contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{
                "sectionListRenderer":{"contents":[{},{"musicPlaylistShelfRenderer":{
                    "playlistId":"OLAK_test",
                    "contents":[{"musicResponsiveListItemRenderer":{"flexColumns":[]}},$row],
                    "continuations":[{"nextContinuationData":{"continuation":"page-two"}}]
                }}]}
            }}}]}}
        """)
        val (songs, next) = AlbumPage.songPage(data, album)
        assertEquals("OLAK_test", AlbumPage.getPlaylistId(data))
        assertEquals(listOf("song-one"), songs.map { it.id })
        assertEquals("page-two", next)
    }

    @Test fun canonicalPlaylistIdIgnoresOtherQueryParameters() {
        val data = response("""
            "microformat":{"microformatDataRenderer":{"urlCanonical":"https://music.youtube.com/playlist?list=OLAK_test&feature=share"}}
        """)
        assertEquals("OLAK_test", AlbumPage.getPlaylistId(data))
    }

    @Test fun bothContinuationShapesPreserveTracks() {
        val actions = response("""
            "onResponseReceivedActions":[{},{"appendContinuationItemsAction":{"continuationItems":[$row]}}]
        """)
        val continuation = response("""
            "continuationContents":{"musicPlaylistShelfContinuation":{"contents":[$row]}}
        """)
        assertEquals("song-one", AlbumPage.getSongs(actions, album).single().id)
        assertEquals(AlbumPage.getSongs(actions, album), AlbumPage.getSongs(continuation, album))
    }
}
