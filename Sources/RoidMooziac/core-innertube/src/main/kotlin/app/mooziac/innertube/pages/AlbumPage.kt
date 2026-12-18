package app.mooziac.innertube.pages

import app.mooziac.innertube.models.Album
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.MusicResponsiveHeaderRenderer
import app.mooziac.innertube.models.MusicResponsiveListItemRenderer
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.SectionListRenderer
import app.mooziac.innertube.models.getContinuation
import app.mooziac.innertube.models.getItems
import app.mooziac.innertube.models.oddElements
import app.mooziac.innertube.models.response.BrowseResponse
import app.mooziac.innertube.models.splitBySeparator
import app.mooziac.innertube.utils.parseTime

data class AlbumPage(
    val album: AlbumItem,
    val songs: List<SongItem>,
    val otherVersions: List<AlbumItem>,
    val releasesForYou: List<AlbumItem> = emptyList(),
    val description: String? = null,
    val descriptionRuns: List<app.mooziac.innertube.models.Run>? = null,
) {
    companion object {
        // Headers and tracks can move between tabs, or below a description or banner.
        private fun sections(response: BrowseResponse): List<SectionListRenderer.Content> = buildList {
            val contents = response.contents
            addAll(contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer?.contents.orEmpty())
            contents?.twoColumnBrowseResultsRenderer?.tabs.orEmpty().forEach {
                addAll(it?.tabRenderer?.content?.sectionListRenderer?.contents.orEmpty())
            }
            contents?.singleColumnBrowseResultsRenderer?.tabs.orEmpty().forEach {
                addAll(it.tabRenderer.content?.sectionListRenderer?.contents.orEmpty())
            }
            addAll(contents?.sectionListRenderer?.contents.orEmpty())
        }

        fun getPlaylistId(response: BrowseResponse): String? {
            val canonical = response.microformat?.microformatDataRenderer?.urlCanonical.orEmpty()
            return Regex("[?&]list=([A-Za-z0-9_-]+)").find(canonical)?.groupValues?.get(1)
                ?: sections(response).firstNotNullOfOrNull { it.musicPlaylistShelfRenderer?.playlistId }
                ?: getHeader(response)?.buttons?.firstNotNullOfOrNull {
                    it.musicPlayButtonRenderer?.playNavigationEndpoint?.anyWatchEndpoint?.playlistId
                }
                ?: response.header?.musicDetailHeaderRenderer?.menu?.menuRenderer?.topLevelButtons
                    ?.firstNotNullOfOrNull { it.buttonRenderer?.navigationEndpoint?.anyWatchEndpoint?.playlistId }
        }

        fun getTitle(response: BrowseResponse): String? {
            val title = getHeader(response)?.title ?: response.header?.musicDetailHeaderRenderer?.title
            return title?.runs?.firstOrNull()?.text
        }

        fun getYear(response: BrowseResponse): Int? {
            val title = getHeader(response)?.subtitle ?: response.header?.musicDetailHeaderRenderer?.subtitle
            return title?.runs?.lastOrNull()?.text?.toIntOrNull()
        }

        fun getThumbnail(response: BrowseResponse): String? {
            return getHeader(response)?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl()
                ?: response.background?.musicThumbnailRenderer?.getThumbnailUrl()
                ?: response.header?.musicDetailHeaderRenderer?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl()
                ?: response.header?.musicDetailHeaderRenderer?.thumbnail?.croppedSquareThumbnailRenderer?.getThumbnailUrl()
        }

        fun getArtists(response: BrowseResponse): List<Artist> {
            val artists = getHeader(response)?.straplineTextOne?.runs?.oddElements()?.map {
                Artist(
                    name = it.text,
                    id = it.navigationEndpoint?.browseEndpoint?.browseId
                )
            } ?: response.header?.musicDetailHeaderRenderer?.subtitle?.runs?.splitBySeparator()?.getOrNull(1)?.oddElements()?.map {
                Artist(
                    name = it.text,
                    id = it.navigationEndpoint?.browseEndpoint?.browseId
                )
            } ?: emptyList()

            return artists
        }

        private fun getHeader(response: BrowseResponse): MusicResponsiveHeaderRenderer? =
            sections(response).firstNotNullOfOrNull { it.musicResponsiveHeaderRenderer }

        internal fun songPage(response: BrowseResponse, album: AlbumItem?): Pair<List<SongItem>, String?> {
            for (section in sections(response)) {
                val playlist = section.musicPlaylistShelfRenderer
                val shelf = section.musicShelfRenderer
                val rows = playlist?.contents ?: shelf?.contents ?: continue
                val songs = rows.getItems().mapNotNull { getSong(it, album) }
                if (songs.isNotEmpty()) {
                    val token = rows.getContinuation() ?: playlist?.continuations?.getContinuation()
                        ?: shelf?.continuations?.getContinuation()
                    return songs to token
                }
            }
            val playlist = response.continuationContents?.musicPlaylistShelfContinuation
            val shelf = response.continuationContents?.musicShelfContinuation
            val rows = response.onResponseReceivedActions.orEmpty()
                .flatMap { it.appendContinuationItemsAction?.continuationItems.orEmpty() }
                .ifEmpty { playlist?.contents ?: shelf?.contents.orEmpty() }
            return rows.getItems().mapNotNull { getSong(it, album) } to
                (rows.getContinuation() ?: playlist?.continuations?.getContinuation() ?: shelf?.continuations?.getContinuation())
        }

        fun getSongs(response: BrowseResponse, album: AlbumItem): List<SongItem> = songPage(response, album).first

        fun getSong(renderer: MusicResponsiveListItemRenderer, album: AlbumItem? = null): SongItem? {
            // Extract library tokens using the new method that properly handles multiple toggle items
            val libraryTokens = PageHelper.extractLibraryTokensFromMenuItems(renderer.menu?.menuRenderer?.items)

            val runs = renderer.flexColumns.flatMap { it.musicResponsiveListItemFlexColumnRenderer.text?.runs.orEmpty() }
            val watchRun = runs.firstOrNull { it.navigationEndpoint?.watchEndpoint?.videoId != null }
            val videoId = renderer.playlistItemData?.videoId ?: renderer.navigationEndpoint?.watchEndpoint?.videoId
                ?: renderer.overlay?.musicItemThumbnailOverlayRenderer?.content?.musicPlayButtonRenderer
                    ?.playNavigationEndpoint?.watchEndpoint?.videoId
                ?: watchRun?.navigationEndpoint?.watchEndpoint?.videoId
            if (videoId.isNullOrBlank()) return null
            val title = watchRun?.text ?: runs.firstOrNull()?.text
            if (title.isNullOrBlank()) return null
            return SongItem(
                id = videoId,
                title = title,
                artists = PageHelper.extractRuns(renderer.flexColumns, "MUSIC_PAGE_TYPE_ARTIST").map{
                    Artist(
                        name = it.text,
                        id = it.navigationEndpoint?.browseEndpoint?.browseId
                    )
                }.ifEmpty {
                    // Fallback to album artists if no artists found in song data
                    album?.artists ?: emptyList()
                },
                album = album?.let {
                    Album(it.title, it.browseId)
                } ?: renderer.flexColumns.getOrNull(2)?.musicResponsiveListItemFlexColumnRenderer?.text?.runs?.firstOrNull()?.let {
                    Album(
                        name = it.text,
                        id = it.navigationEndpoint?.browseEndpoint?.browseId ?: return@let null
                    )
                },
                duration = renderer.fixedColumns?.firstOrNull()
                    ?.musicResponsiveListItemFlexColumnRenderer?.text?.runs?.firstOrNull()
                    ?.text?.parseTime(),
                musicVideoType = renderer.musicVideoType,
                thumbnail = renderer.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl() ?: album?.thumbnail.orEmpty(),
                explicit = renderer.badges?.find {
                    it.musicInlineBadgeRenderer?.icon?.iconType == "MUSIC_EXPLICIT_BADGE"
                } != null,
                libraryAddToken = libraryTokens.addToken,
                libraryRemoveToken = libraryTokens.removeToken
            )
        }
    }
}
