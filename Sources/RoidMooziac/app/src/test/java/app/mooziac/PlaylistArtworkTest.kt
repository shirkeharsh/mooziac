package app.mooziac

import app.mooziac.core.data.ArtworkUrl
import app.mooziac.core.spotify.largestSpotifyCover
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PlaylistArtworkTest {
    @Test fun playlistAndCollageRequestDifferentCoverSizes() {
        val url = "https://lh3.googleusercontent.com/playlist=w60-h60-l90-rj"
        assertEquals("https://lh3.googleusercontent.com/playlist=w720-h720-l95-rj",
            ArtworkUrl.playlistCover(url, tile = false))
        assertEquals("https://lh3.googleusercontent.com/playlist=w360-h360-l95-rj",
            ArtworkUrl.playlistCover(url, tile = true))
        assertEquals("https://i.ytimg.com/vi/example/maxresdefault.jpg",
            ArtworkUrl.playlistCover("https://i.ytimg.com/vi/example/mqdefault.jpg", tile = false))
    }

    @Test fun storedMosaicsUpgradeWhileOpaqueUrlsAndLocalArtworkStayIntact() {
        assertEquals("https://mosaic.scdn.co/640/abcd",
            ArtworkUrl.playlistCover("https://mosaic.scdn.co/60/abcd", tile = false))
        for (url in listOf("content://media/albumart/42", "file:///music/cover.jpg",
                "https://i.scdn.co/image/abcdef", "https://example.org/60/original.jpg")) {
            assertEquals(url, ArtworkUrl.playlistCover(url, tile = false))
        }
    }

    @Test fun spotifyCoverChoiceUsesDimensionsInEitherOrder() {
        fun cover(name: String, width: Int, height: Int) = buildJsonObject {
            put("url", name)
            put("width", width)
            put("height", height)
        }
        val choices = listOf(cover("large", 640, 640), cover("wide", 1280, 180),
            cover("small", 60, 60), cover("", 1000, 1000))
        assertEquals("large", largestSpotifyCover(choices))
        assertEquals("large", largestSpotifyCover(choices.reversed()))
        assertNull(largestSpotifyCover(emptyList()))
    }
}
