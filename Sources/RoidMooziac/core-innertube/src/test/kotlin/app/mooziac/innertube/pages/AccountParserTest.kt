package app.mooziac.innertube.pages

import app.mooziac.innertube.YouTubeWebApi
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.MusicResponsiveListItemRenderer
import app.mooziac.innertube.models.MusicTwoRowItemRenderer
import app.mooziac.innertube.models.PlaylistItem
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class AccountParserTest {
    private val json = Json { ignoreUnknownKeys = true; explicitNulls = false }

    @Test
    fun playlistTrackParsesWithoutSetVideoIdOrThumbnail() {
        val raw = """
            {
              "playlistItemData": {"videoId": "track123"},
              "flexColumns": [
                {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [{"text": "Track Title"}]}}},
                {"musicResponsiveListItemFlexColumnRenderer": {"text": {"runs": [{"text": "Artist Name"}]}}}
              ]
            }
        """.trimIndent()
        val renderer = json.decodeFromString(MusicResponsiveListItemRenderer.serializer(), raw)
        val song = PlaylistPage.fromMusicResponsiveListItemRenderer(renderer)
        assertNotNull(song)
        assertEquals("track123", song?.id)
        assertEquals("Track Title", song?.title)
        assertEquals("", song?.thumbnail)
        assertNull(song?.setVideoId)
    }

    @Test
    fun libraryPlaylistParsesWithoutCoverOrShuffleButton() {
        val raw = """
            {
              "title": {"runs": [{"text": "Saved Mix"}]},
              "thumbnailRenderer": {},
              "navigationEndpoint": {
                "browseEndpoint": {
                  "browseId": "VLPL123",
                  "browseEndpointContextSupportedConfigs": {
                    "browseEndpointContextMusicConfig": {"pageType": "MUSIC_PAGE_TYPE_PLAYLIST"}
                  }
                }
              }
            }
        """.trimIndent()
        val renderer = json.decodeFromString(MusicTwoRowItemRenderer.serializer(), raw)
        val item = LibraryPage.fromMusicTwoRowItemRenderer(renderer) as? PlaylistItem
        assertNotNull(item)
        assertEquals("PL123", item?.id)
        assertEquals("Saved Mix", item?.title)
        assertNull(item?.thumbnail)
        assertNull(item?.shuffleEndpoint)
    }

    @Test
    fun libraryArtistParsesWithoutShuffleOrRadioEndpoints() {
        val raw = """
            {
              "title": {"runs": [{"text": "Some Artist"}]},
              "thumbnailRenderer": {
                "musicThumbnailRenderer": {
                  "thumbnail": {"thumbnails": [{"url": "https://example.com/a.jpg"}]}
                }
              },
              "navigationEndpoint": {
                "browseEndpoint": {
                  "browseId": "UCartist123",
                  "browseEndpointContextSupportedConfigs": {
                    "browseEndpointContextMusicConfig": {"pageType": "MUSIC_PAGE_TYPE_ARTIST"}
                  }
                }
              }
            }
        """.trimIndent()
        val renderer = json.decodeFromString(MusicTwoRowItemRenderer.serializer(), raw)
        val item = LibraryPage.fromMusicTwoRowItemRenderer(renderer) as? ArtistItem
        assertNotNull(item)
        assertEquals("UCartist123", item?.id)
        assertEquals("Some Artist", item?.title)
        assertNull(item?.shuffleEndpoint)
        assertNull(item?.radioEndpoint)
    }

    @Test
    fun parseChannelsReadsChannelsAndContinuation() {
        val raw = """
            {
              "contents": {
                "items": [
                  {
                    "channelRenderer": {
                      "channelId": "UC123",
                      "title": {"simpleText": "Channel One"},
                      "thumbnail": {"thumbnails": [{"url": "https://example.com/c1.jpg"}]}
                    }
                  },
                  {
                    "continuationItemRenderer": {
                      "continuationEndpoint": {"continuationCommand": {"token": "next-ch"}}
                    }
                  }
                ]
              }
            }
        """.trimIndent()
        val (channels, next) = YouTubeWebApi.parseChannels(json.parseToJsonElement(raw).jsonObject)
        assertEquals(1, channels.size)
        assertEquals("UC123", channels.single().channelId)
        assertEquals("Channel One", channels.single().title)
        assertEquals("next-ch", next)
    }
}
