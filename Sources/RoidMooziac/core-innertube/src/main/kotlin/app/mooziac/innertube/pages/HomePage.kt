package app.mooziac.innertube.pages

import app.mooziac.innertube.models.Album
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.BrowseEndpoint
import app.mooziac.innertube.models.MusicCarouselShelfRenderer
import app.mooziac.innertube.models.MusicResponsiveListItemRenderer
import app.mooziac.innertube.models.MusicTwoRowItemRenderer
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SectionListRenderer
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.YTItem
import app.mooziac.innertube.models.oddElements
import app.mooziac.innertube.models.filterExplicit
import app.mooziac.innertube.models.filterVideoSongs

/** Dynamically parsed sections returned by YouTube Music's FEmusic_home browse endpoint. */
data class HomePage(
    val chips: List<Chip>?,
    val sections: List<Section>,
    val continuation: String? = null,
) {
    data class Chip(
        val title: String,
        val endpoint: BrowseEndpoint?,
        val deselectEndPoint: BrowseEndpoint?,
    ) {
        companion object {
            fun fromChipCloudChipRenderer(renderer: SectionListRenderer.Header.ChipCloudRenderer.Chip): Chip? =
                Chip(
                    title = renderer.chipCloudChipRenderer.text?.runs?.firstOrNull()?.text ?: return null,
                    endpoint = renderer.chipCloudChipRenderer.navigationEndpoint.browseEndpoint,
                    deselectEndPoint = renderer.chipCloudChipRenderer.onDeselectedCommand?.browseEndpoint,
                )
        }
    }

    data class Section(
        val title: String,
        val label: String?,
        val thumbnail: String?,
        val endpoint: BrowseEndpoint?,
        val items: List<YTItem>,
        val ranked: Boolean = false,
    ) {
        /** Stable across continuation pages, while allowing identically titled but different shelves. */
        val stableKey: String
            get() = buildString {
                append(endpoint?.browseId.orEmpty())
                endpoint?.params?.let { append('?').append(it) }
                append('|')
                append(title)
                append('|')
                items.take(3).forEach { append(it.id).append(',') }
            }

        companion object {
            fun fromSectionListRendererContent(content: SectionListRenderer.Content): Section? {
                val carousel = content.musicCarouselShelfRenderer
                if (carousel != null) return fromMusicCarouselShelfRenderer(carousel)

                val shelf = content.musicShelfRenderer
                if (shelf != null) {
                    val title = shelf.title?.runs?.firstOrNull()?.text ?: "Music"
                    return create(
                        title = title,
                        endpoint = shelf.bottomEndpoint?.browseEndpoint
                            ?: shelf.moreContentButton?.buttonRenderer?.navigationEndpoint?.browseEndpoint,
                        items = shelf.contents.orEmpty().mapNotNull { it.musicResponsiveListItemRenderer?.let(::fromResponsiveItem) },
                    )
                }

                val card = content.musicCardShelfRenderer
                if (card != null) {
                    val title = card.header?.musicCardShelfHeaderBasicRenderer?.title?.runs?.firstOrNull()?.text
                        ?: card.title.runs?.firstOrNull()?.text
                        ?: return null
                    return create(
                        title = title,
                        label = card.subtitle.runs?.firstOrNull()?.text,
                        thumbnail = card.thumbnail.musicThumbnailRenderer?.getThumbnailUrl(),
                        endpoint = card.onTap.browseEndpoint,
                        items = card.contents.orEmpty().mapNotNull { it.musicResponsiveListItemRenderer?.let(::fromResponsiveItem) },
                    )
                }

                val grid = content.gridRenderer
                if (grid != null) {
                    val title = grid.header?.gridHeaderRenderer?.title?.runs?.firstOrNull()?.text
                        ?: if (grid.items.any { it.musicNavigationButtonRenderer != null }) "Moods & genres" else "Music"
                    return create(
                        title = title,
                        items = grid.items.mapNotNull { item ->
                            item.musicTwoRowItemRenderer?.let(::fromMusicTwoRowItemRenderer)
                                ?: item.musicNavigationButtonRenderer?.let(::fromMusicNavigationButtonRenderer)
                        },
                    )
                }

                val itemSection = content.itemSectionRenderer
                if (itemSection != null) {
                    return create(
                        title = "Music",
                        items = itemSection.contents.orEmpty()
                            .mapNotNull { it.musicResponsiveListItemRenderer?.let(::fromResponsiveItem) },
                    )
                }

                val playlistShelf = content.musicPlaylistShelfRenderer
                if (playlistShelf != null) {
                    return create(
                        title = "Playlist",
                        endpoint = playlistShelf.playlistId?.let { BrowseEndpoint(it) },
                        items = playlistShelf.contents.mapNotNull {
                            it.musicResponsiveListItemRenderer?.let(::fromResponsiveItem)
                        },
                    )
                }

                return null
            }

            fun fromMusicCarouselShelfRenderer(renderer: MusicCarouselShelfRenderer): Section? {
                val header = renderer.header?.musicCarouselShelfBasicHeaderRenderer
                val title = header?.title?.runs?.firstOrNull()?.text ?: "Music"
                return create(
                    title = title,
                    label = header?.strapline?.runs?.firstOrNull()?.text,
                    thumbnail = header?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl(),
                    endpoint = header?.moreContentButton?.buttonRenderer?.navigationEndpoint?.browseEndpoint,
                    items = renderer.contents.mapNotNull { content ->
                        content.musicTwoRowItemRenderer?.let(::fromMusicTwoRowItemRenderer)
                            ?: content.musicResponsiveListItemRenderer?.let(::fromResponsiveItem)
                            ?: content.musicNavigationButtonRenderer?.let(::fromMusicNavigationButtonRenderer)
                    },
                )
            }

            private fun fromMusicNavigationButtonRenderer(renderer: app.mooziac.innertube.models.MusicNavigationButtonRenderer): BrowseItem? {
                val endpoint = renderer.clickCommand.browseEndpoint ?: return null
                val title = renderer.buttonText.runs?.firstOrNull()?.text?.takeIf { it.isNotBlank() } ?: return null
                return BrowseItem(endpoint, title, accentColor = renderer.solid?.leftStripeColor)
            }

            private fun create(
                title: String,
                label: String? = null,
                thumbnail: String? = null,
                endpoint: BrowseEndpoint? = null,
                items: List<YTItem>,
            ): Section? {
                val cleanedTitle = title.trim().ifBlank { return null }
                val uniqueItems = items.distinctBy { "${it::class.simpleName}:${it.id}" }
                if (uniqueItems.isEmpty()) return null
                return Section(cleanedTitle, label?.takeIf { it.isNotBlank() }, thumbnail, endpoint, uniqueItems)
            }

            private fun fromResponsiveItem(renderer: MusicResponsiveListItemRenderer): YTItem? =
                runCatching { LibraryPage.fromMusicResponsiveListItemRenderer(renderer) }.getOrNull()

            private fun fromMusicTwoRowItemRenderer(renderer: MusicTwoRowItemRenderer): YTItem? {
                val title = renderer.title.runs?.firstOrNull()?.text?.takeIf { it.isNotBlank() } ?: return null
                val thumbnail = renderer.thumbnailRenderer.musicThumbnailRenderer?.getThumbnailUrl()
                val browseEndpoint = renderer.navigationEndpoint.browseEndpoint
                val playEndpoint = renderer.thumbnailOverlay?.musicItemThumbnailOverlayRenderer
                    ?.content?.musicPlayButtonRenderer?.playNavigationEndpoint

                return when {
                    renderer.isSong -> {
                        val videoId = renderer.navigationEndpoint.watchEndpoint?.videoId
                            ?: playEndpoint?.watchEndpoint?.videoId
                            ?: return null
                        val subtitleRuns = renderer.subtitle?.runs?.oddElements().orEmpty()
                        val artists = subtitleRuns.filter { run ->
                            val id = run.navigationEndpoint?.browseEndpoint?.browseId
                            id != null && !id.startsWith("MPREb_") && !id.startsWith("VL")
                        }.map { run -> Artist(run.text, run.navigationEndpoint?.browseEndpoint?.browseId) }
                            .ifEmpty {
                                subtitleRuns.firstOrNull { run ->
                                    run.navigationEndpoint?.browseEndpoint?.browseId?.startsWith("MPREb_") != true
                                }?.let { listOf(Artist(it.text, it.navigationEndpoint?.browseEndpoint?.browseId)) }.orEmpty()
                            }
                        val albumRun = subtitleRuns.firstOrNull {
                            it.navigationEndpoint?.browseEndpoint?.browseId?.startsWith("MPREb_") == true
                        }
                        SongItem(
                            id = videoId,
                            title = title,
                            artists = artists,
                            album = albumRun?.navigationEndpoint?.browseEndpoint?.browseId?.let {
                                Album(albumRun.text, it)
                            },
                            duration = null,
                            musicVideoType = renderer.musicVideoType,
                            thumbnail = thumbnail.orEmpty(),
                            explicit = renderer.subtitleBadges.orEmpty().any {
                                it.musicInlineBadgeRenderer?.icon?.iconType == "MUSIC_EXPLICIT_BADGE"
                            },
                            endpoint = playEndpoint?.watchEndpoint ?: renderer.navigationEndpoint.watchEndpoint,
                        )
                    }

                    renderer.isAlbum && browseEndpoint != null -> AlbumItem(
                        browseId = browseEndpoint.browseId,
                        playlistId = playEndpoint?.anyWatchEndpoint?.playlistId ?: browseEndpoint.browseId,
                        title = title,
                        artists = renderer.subtitle?.runs?.oddElements()?.map { Artist(it.text, it.navigationEndpoint?.browseEndpoint?.browseId) },
                        thumbnail = thumbnail.orEmpty(),
                        explicit = renderer.subtitleBadges.orEmpty().any {
                            it.musicInlineBadgeRenderer?.icon?.iconType == "MUSIC_EXPLICIT_BADGE"
                        },
                    )

                    renderer.isPlaylist && browseEndpoint != null -> PlaylistItem(
                        id = browseEndpoint.browseId.removePrefix("VL"),
                        title = title,
                        author = renderer.subtitle?.runs?.firstOrNull()?.let {
                            Artist(it.text, it.navigationEndpoint?.browseEndpoint?.browseId)
                        },
                        songCountText = renderer.subtitle?.runs?.lastOrNull()?.text,
                        thumbnail = thumbnail,
                        playEndpoint = playEndpoint?.watchPlaylistEndpoint,
                        shuffleEndpoint = renderer.menu?.menuRenderer?.items?.firstOrNull {
                            it.menuNavigationItemRenderer?.icon?.iconType == "MUSIC_SHUFFLE"
                        }?.menuNavigationItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                        radioEndpoint = renderer.menu?.menuRenderer?.items?.firstOrNull {
                            it.menuNavigationItemRenderer?.icon?.iconType == "MIX"
                        }?.menuNavigationItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                    )

                    renderer.isArtist && browseEndpoint != null -> ArtistItem(
                        id = browseEndpoint.browseId,
                        title = title,
                        thumbnail = thumbnail,
                        playEndpoint = playEndpoint?.watchPlaylistEndpoint,
                        shuffleEndpoint = renderer.menu?.menuRenderer?.items?.firstOrNull {
                            it.menuNavigationItemRenderer?.icon?.iconType == "MUSIC_SHUFFLE"
                        }?.menuNavigationItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                        radioEndpoint = renderer.menu?.menuRenderer?.items?.firstOrNull {
                            it.menuNavigationItemRenderer?.icon?.iconType == "MIX"
                        }?.menuNavigationItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                    )

                    browseEndpoint != null -> BrowseItem(browseEndpoint, title, thumbnail)
                    else -> null
                }
            }
        }
    }

    fun filterExplicit(enabled: Boolean = true) =
        if (enabled) copy(sections = sections.map { section ->
            section.copy(items = section.items.filterExplicit())
        }) else this

    fun filterVideoSongs(disableVideos: Boolean = false) =
        if (disableVideos) copy(sections = sections.map { section ->
            section.copy(items = section.items.filterVideoSongs(true))
        }) else this
}
