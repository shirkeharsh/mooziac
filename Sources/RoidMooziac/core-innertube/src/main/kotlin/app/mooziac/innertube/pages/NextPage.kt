package app.mooziac.innertube.pages

import app.mooziac.innertube.models.Album
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.BrowseEndpoint
import app.mooziac.innertube.models.PlaylistPanelVideoRenderer
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.WatchEndpoint
import app.mooziac.innertube.models.oddElements
import app.mooziac.innertube.models.splitBySeparator
import app.mooziac.innertube.utils.parseTime

data class NextResult(
    val title: String? = null,
    val items: List<SongItem>,
    val currentIndex: Int? = null,
    val lyricsEndpoint: BrowseEndpoint? = null,
    val relatedEndpoint: BrowseEndpoint? = null,
    val continuation: String?,
    val endpoint: WatchEndpoint, // current or continuation next endpoint
)

object NextPage {
    fun fromPlaylistPanelVideoRenderer(renderer: PlaylistPanelVideoRenderer): SongItem? {
        val longByLineRuns = renderer.longBylineText?.runs?.splitBySeparator() ?: return null

        // Extract library tokens using the new method that properly handles multiple toggle items
        val libraryTokens = PageHelper.extractLibraryTokensFromMenuItems(renderer.menu?.menuRenderer?.items)

        val videoId = renderer.videoId ?: return null
        val artists = longByLineRuns.firstOrNull()?.oddElements()?.map {
            Artist(
                name = it.text,
                id = it.navigationEndpoint?.browseEndpoint?.browseId,
            )
        }?.ifEmpty { null }
            ?: listOf(Artist(name = renderer.shortBylineText?.runs?.firstOrNull()?.text ?: "YouTube Music", id = null))

        return SongItem(
            id = videoId,
            title =
                renderer.title
                    ?.runs
                    ?.firstOrNull()
                    ?.text ?: return null,
            artists = artists,
            album =
                longByLineRuns
                    .getOrNull(1)
                    ?.firstOrNull()
                    ?.takeIf {
                        it.navigationEndpoint?.browseEndpoint != null
                    }?.let {
                        Album(
                            name = it.text,
                            id = it.navigationEndpoint?.browseEndpoint?.browseId!!,
                        )
                    },
            duration =
                renderer.lengthText
                    ?.runs
                    ?.firstOrNull()
                    ?.text
                    ?.parseTime() ?: 0,
            musicVideoType = renderer.navigationEndpoint.musicVideoType,
            thumbnail =
                renderer.thumbnail.thumbnails
                    .lastOrNull()
                    ?.url ?: "https://i.ytimg.com/vi/$videoId/hqdefault.jpg",
            explicit =
                renderer.badges?.find {
                    it.musicInlineBadgeRenderer?.icon?.iconType == "MUSIC_EXPLICIT_BADGE"
                } != null,
            libraryAddToken = libraryTokens.addToken,
            libraryRemoveToken = libraryTokens.removeToken
        )
    }
}
