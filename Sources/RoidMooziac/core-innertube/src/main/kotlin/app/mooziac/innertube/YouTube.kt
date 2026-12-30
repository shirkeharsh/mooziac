package app.mooziac.innertube

import app.mooziac.innertube.models.AccountInfo
import app.mooziac.innertube.models.YTItem
import app.mooziac.innertube.models.AlbumItem
import app.mooziac.innertube.models.Artist
import app.mooziac.innertube.models.ArtistItem
import app.mooziac.innertube.models.BrowseEndpoint
import app.mooziac.innertube.models.BrowseItem
import app.mooziac.innertube.models.GridRenderer
import app.mooziac.innertube.models.MediaInfo
import app.mooziac.innertube.models.MusicResponsiveListItemRenderer
import app.mooziac.innertube.models.MusicTwoRowItemRenderer
import app.mooziac.innertube.models.MusicCarouselShelfRenderer
import app.mooziac.innertube.models.MusicShelfRenderer
import app.mooziac.innertube.models.SectionListRenderer
import app.mooziac.innertube.models.PlaylistItem
import app.mooziac.innertube.models.SearchSuggestions
import app.mooziac.innertube.models.Run
import app.mooziac.innertube.models.SongItem
import app.mooziac.innertube.models.WatchEndpoint
import app.mooziac.innertube.models.WatchEndpoint.WatchEndpointMusicSupportedConfigs.WatchEndpointMusicConfig.Companion.MUSIC_VIDEO_TYPE_ATV
import app.mooziac.innertube.models.YouTubeClient
import app.mooziac.innertube.models.YouTubeClient.Companion.WEB
import app.mooziac.innertube.models.YouTubeClient.Companion.WEB_REMIX
import app.mooziac.innertube.models.YouTubeLocale
import app.mooziac.innertube.models.extractCountText
import app.mooziac.innertube.models.getContinuation
import app.mooziac.innertube.models.getItems
import app.mooziac.innertube.models.oddElements
import app.mooziac.innertube.models.response.AccountMenuResponse
import app.mooziac.innertube.models.response.BrowseResponse
import app.mooziac.innertube.models.response.CreatePlaylistResponse
import app.mooziac.innertube.models.response.EditPlaylistResponse
import app.mooziac.innertube.models.response.FeedbackResponse
import app.mooziac.innertube.models.response.GetQueueResponse
import app.mooziac.innertube.models.response.GetSearchSuggestionsResponse
import app.mooziac.innertube.models.response.GetTranscriptResponse
import app.mooziac.innertube.models.response.ImageUploadResponse
import app.mooziac.innertube.models.response.NextResponse
import app.mooziac.innertube.models.response.PlayerResponse
import app.mooziac.innertube.models.response.SearchResponse
import app.mooziac.innertube.models.comment.CommentThreadRenderer
import app.mooziac.innertube.models.comment.CommentResponse
import app.mooziac.innertube.pages.AlbumPage
import app.mooziac.innertube.pages.ArtistItemsContinuationPage
import app.mooziac.innertube.pages.ArtistItemsPage
import app.mooziac.innertube.pages.ArtistPage
import app.mooziac.innertube.pages.ChartsPage
import app.mooziac.innertube.pages.BrowseResult
import app.mooziac.innertube.pages.ExplorePage
import app.mooziac.innertube.pages.HistoryPage
import app.mooziac.innertube.pages.HomePage
import app.mooziac.innertube.pages.LibraryContinuationPage
import app.mooziac.innertube.pages.LibraryPage
import app.mooziac.innertube.pages.MoodAndGenres
import app.mooziac.innertube.pages.NewReleaseAlbumPage
import app.mooziac.innertube.pages.NextPage
import app.mooziac.innertube.pages.NextResult
import app.mooziac.innertube.pages.PlaylistContinuationPage
import app.mooziac.innertube.pages.PlaylistPage
import app.mooziac.innertube.pages.RelatedPage
import app.mooziac.innertube.pages.SearchPage
import app.mooziac.innertube.pages.SearchResult
import app.mooziac.innertube.pages.SearchSuggestionPage
import app.mooziac.innertube.pages.SearchSummary
import app.mooziac.innertube.pages.SearchSummaryPage
import io.ktor.client.call.body
import io.ktor.client.statement.bodyAsText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.Proxy
import kotlin.random.Random

// A refused rating can arrive as a successful HTTP response.
internal fun checkRatingResponse(response: JsonObject) {
    val context = response["responseContext"] as? JsonObject
    val web = context?.get("mainAppWebResponseContext") as? JsonObject
    val status = (response["status"] as? JsonPrimitive)?.contentOrNull
    check(response.isNotEmpty() && "error" !in response &&
        (web?.get("loggedOut") as? JsonPrimitive)?.contentOrNull != "true" &&
        (status == null || status == "STATUS_SUCCEEDED" || status == "OK")
    ) { "YouTube Music did not accept the rating" }
}

/**
 * Parse useful data with [InnerTube] sending requests.
 * Modified from [ViMusic](https://github.com/vfsfitvnm/ViMusic)
 */
object YouTube {
    private val innerTube = InnerTube()

    var locale: YouTubeLocale
        get() = innerTube.locale
        set(value) {
            innerTube.locale = value
        }
    var visitorData: String?
        get() = innerTube.visitorData
        set(value) {
            innerTube.visitorData = value
        }
    var dataSyncId: String?
        get() = innerTube.dataSyncId
        set(value) {
            innerTube.dataSyncId = value
        }
    var cookie: String?
        get() = innerTube.cookie
        set(value) {
            innerTube.cookie = value
        }
    var proxy: Proxy?
        get() = innerTube.proxy
        set(value) {
            innerTube.proxy = value
        }

    var proxyAuth: String?
        get() = innerTube.proxyAuth
        set(value) {
            innerTube.proxyAuth = value
        }
    var useLoginForBrowse: Boolean
        get() = innerTube.useLoginForBrowse
        set(value) {
            innerTube.useLoginForBrowse = value
        }

    var ipVersion: app.mooziac.innertube.models.IpVersion
        get() = innerTube.ipVersion
        set(value) {
            innerTube.ipVersion = value
        }

    suspend fun refreshVisitorData(): Result<String> = visitorData().onSuccess {
        visitorData = it
    }

    fun clearGuestSession() {
        visitorData = null
        dataSyncId = null
    }

    suspend fun searchSuggestions(query: String): Result<SearchSuggestions> = runCatching {
        val response = innerTube.getSearchSuggestions(WEB_REMIX, query).body<GetSearchSuggestionsResponse>()
        SearchSuggestions(
            queries = response.contents?.getOrNull(0)?.searchSuggestionsSectionRenderer?.contents?.mapNotNull { content ->
                content.searchSuggestionRenderer?.suggestion?.runs?.joinToString(separator = "") { it.text }
            }.orEmpty(),
            recommendedItems = response.contents?.getOrNull(1)?.searchSuggestionsSectionRenderer?.contents?.mapNotNull {
                it.musicResponsiveListItemRenderer?.let { renderer ->
                    SearchSuggestionPage.fromMusicResponsiveListItemRenderer(renderer)
                }
            }.orEmpty()
        )
    }

    suspend fun searchSummary(query: String): Result<SearchSummaryPage> = runCatching {
        val response = innerTube.search(WEB_REMIX, query).body<SearchResponse>()
        val contents = response.contents?.tabbedSearchResultsRenderer?.tabs?.firstOrNull()
            ?.tabRenderer?.content?.sectionListRenderer?.contents.orEmpty()

        val shelfSummaries = contents.mapNotNull { it ->
            if (it.musicCardShelfRenderer != null) {
                SearchSummary(
                    title = it.musicCardShelfRenderer.header?.musicCardShelfHeaderBasicRenderer?.title?.runs?.firstOrNull()?.text ?: YouTubeConstants.DEFAULT_TOP_RESULT,
                    items = listOfNotNull(SearchSummaryPage.fromMusicCardShelfRenderer(it.musicCardShelfRenderer))
                        .plus(
                            it.musicCardShelfRenderer.contents
                                ?.mapNotNull { it.musicResponsiveListItemRenderer }
                                ?.mapNotNull(SearchSummaryPage.Companion::fromMusicResponsiveListItemRenderer)
                                .orEmpty()
                        )
                        .distinctBy { it.id }
                        .ifEmpty { null } ?: return@mapNotNull null
                )
            } else if (it.musicShelfRenderer != null) {
                SearchSummary(
                    title = it.musicShelfRenderer.title?.runs?.firstOrNull()?.text ?: YouTubeConstants.DEFAULT_OTHER_RESULTS,
                    items = it.musicShelfRenderer.contents?.getItems()
                        ?.mapNotNull {
                            SearchSummaryPage.fromMusicResponsiveListItemRenderer(it)
                        }
                        ?.distinctBy { it.id }
                        ?.ifEmpty { null } ?: return@mapNotNull null
                )
            } else {
                null
            }
        }

        val flatItems = contents
            .mapNotNull { it.itemSectionRenderer }
            .flatMap { it.contents.orEmpty() }
            .mapNotNull { it.musicResponsiveListItemRenderer }
            .mapNotNull { SearchSummaryPage.fromMusicResponsiveListItemRenderer(it) }

        val groupedSummaries = mutableListOf<SearchSummary>()

        val flatSongs = flatItems.filterIsInstance<SongItem>().filter { !it.isVideoSong }
        if (flatSongs.isNotEmpty()) {
            groupedSummaries.add(SearchSummary(title = "Songs", items = flatSongs))
        }

        val flatVideos = flatItems.filterIsInstance<SongItem>().filter { it.isVideoSong }
        if (flatVideos.isNotEmpty()) {
            groupedSummaries.add(SearchSummary(title = "Videos", items = flatVideos))
        }

        val flatAlbums = flatItems.filterIsInstance<AlbumItem>()
        if (flatAlbums.isNotEmpty()) {
            groupedSummaries.add(SearchSummary(title = "Albums", items = flatAlbums))
        }

        val flatArtists = flatItems.filterIsInstance<ArtistItem>()
        if (flatArtists.isNotEmpty()) {
            groupedSummaries.add(SearchSummary(title = "Artists", items = flatArtists))
        }

        val flatPlaylists = flatItems.filterIsInstance<PlaylistItem>()
        if (flatPlaylists.isNotEmpty()) {
            groupedSummaries.add(SearchSummary(title = "Playlists", items = flatPlaylists))
        }

        SearchSummaryPage(
            summaries = shelfSummaries + groupedSummaries
        )
    }

    /** Plain HTTP JSON fallback to standard YouTube (WEB client) when WEB_REMIX returns empty. */
    suspend fun searchWebFallback(query: String): Result<List<SongItem>> = runCatching {
        val response = innerTube.search(WEB, query).body<SearchResponse>()
        val items = mutableListOf<SongItem>()
        val seen = HashSet<String>()
        val sections = response.contents?.tabbedSearchResultsRenderer?.tabs?.firstOrNull()
            ?.tabRenderer?.content?.sectionListRenderer?.contents.orEmpty()
        for (section in sections) {
            val fromShelf = section.musicShelfRenderer?.contents?.getItems()
                ?.mapNotNull { SearchPage.toYTItem(it) as? SongItem }.orEmpty()
            val fromItem = section.itemSectionRenderer?.contents
                ?.mapNotNull { it.musicResponsiveListItemRenderer }
                ?.mapNotNull { SearchSummaryPage.fromMusicResponsiveListItemRenderer(it) as? SongItem }.orEmpty()
            for (song in fromShelf + fromItem) {
                if (seen.add(song.id)) items.add(song)
            }
        }
        items
    }

    suspend fun search(query: String, filter: SearchFilter): Result<SearchResult> = runCatching {
        val response = innerTube.search(WEB_REMIX, query, filter.value).body<SearchResponse>()
        val musicShelfRenderer = response.contents?.tabbedSearchResultsRenderer?.tabs?.firstOrNull()
            ?.tabRenderer?.content?.sectionListRenderer?.contents
            ?.mapNotNull { it.musicShelfRenderer }
            ?.firstOrNull()
        SearchResult(
            items = musicShelfRenderer?.contents?.getItems()?.mapNotNull {
                SearchPage.toYTItem(it)
            }.orEmpty(),
            continuation = musicShelfRenderer?.continuations?.getContinuation()
        )
    }

    suspend fun searchContinuation(continuation: String): Result<SearchResult> = runCatching {
        val response = innerTube.search(WEB_REMIX, continuation = continuation).body<SearchResponse>()
        val items = response.continuationContents?.musicShelfContinuation?.contents
            ?.mapNotNull {
                SearchPage.toYTItem(it.musicResponsiveListItemRenderer)
            } ?: emptyList()
        SearchResult(
            items = items,
            continuation = if (items.isEmpty()) null else response.continuationContents?.musicShelfContinuation?.continuations?.getContinuation()
        )
    }

    suspend fun album(
        browseId: String,
        withSongs: Boolean = true,
        hint: AlbumItem? = null,
        setLogin: Boolean = true,
    ): Result<AlbumPage> = runCatching {
        val response = innerTube.browse(WEB_REMIX, browseId, setLogin = setLogin).body<BrowseResponse>()

        fun mapRuns(runs: List<Run>?): List<Run>? = runs?.map { run ->
            Run(
                text = run.text,
                navigationEndpoint = run.navigationEndpoint
            )
        }

        val descriptionRuns = sequence {
            // Check all tabs in twoColumnBrowseResultsRenderer
            response.contents?.twoColumnBrowseResultsRenderer?.tabs?.forEach { tab ->
                tab?.tabRenderer?.content?.sectionListRenderer?.contents?.forEach { content ->
                    content.musicDescriptionShelfRenderer?.description?.runs?.let { yield(it) }
                }
            }
            // Check all tabs in singleColumnBrowseResultsRenderer
            response.contents?.singleColumnBrowseResultsRenderer?.tabs?.forEach { tab ->
                tab.tabRenderer?.content?.sectionListRenderer?.contents?.forEach { content ->
                    content.musicDescriptionShelfRenderer?.description?.runs?.let { yield(it) }
                }
            }
            // Check headers
            response.header?.musicDetailHeaderRenderer?.description?.runs?.let { yield(it) }
            response.header?.musicImmersiveHeaderRenderer?.description?.runs?.let { yield(it) }
            response.header?.musicEditablePlaylistDetailHeaderRenderer?.header?.musicDetailHeaderRenderer?.description?.runs?.let { yield(it) }
            response.header?.musicEditablePlaylistDetailHeaderRenderer?.header?.musicResponsiveHeaderRenderer?.description?.runs?.let { yield(it) }
            
            // Check musicResponsiveHeaderRenderer in contents
            response.contents?.twoColumnBrowseResultsRenderer?.tabs?.forEach { tab ->
                tab?.tabRenderer?.content?.sectionListRenderer?.contents?.forEach { content ->
                    content.musicResponsiveHeaderRenderer?.description?.runs?.let { yield(it) }
                }
            }
            response.contents?.singleColumnBrowseResultsRenderer?.tabs?.forEach { tab ->
                tab.tabRenderer?.content?.sectionListRenderer?.contents?.forEach { content ->
                    content.musicResponsiveHeaderRenderer?.description?.runs?.let { yield(it) }
                }
            }
        }.firstOrNull()?.let(::mapRuns)

        val description = descriptionRuns?.joinToString(separator = "") { it.text }

        val playlistId = AlbumPage.getPlaylistId(response)?.takeIf { it.isNotBlank() }
            ?: hint?.playlistId?.takeUnless { it == browseId }.orEmpty()
        val albumItem = AlbumItem(
            browseId = browseId,
            playlistId = playlistId,
            title = AlbumPage.getTitle(response) ?: hint?.title ?: error("Missing album title"),
            artists = AlbumPage.getArtists(response).ifEmpty { hint?.artists.orEmpty() },
            year = AlbumPage.getYear(response) ?: hint?.year,
            thumbnail = AlbumPage.getThumbnail(response) ?: hint?.thumbnail.orEmpty(),
            explicit = hint?.explicit ?: false,
            description = description,
        )
        val songs = if (!withSongs) emptyList() else {
            val inline = readAlbumTracks(response, albumItem, setLogin)
            if (inline.isNotEmpty() || playlistId.isBlank()) inline
            else albumSongs(playlistId, albumItem, setLogin).getOrThrow()
        }
        val secondary = response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer?.contents.orEmpty()
        fun relatedAlbums(matches: (String) -> Boolean): List<AlbumItem> =
            secondary.firstOrNull { section ->
                section.musicCarouselShelfRenderer?.header?.musicCarouselShelfBasicHeaderRenderer?.title?.runs
                    ?.any { matches(it.text) } == true
            }?.musicCarouselShelfRenderer?.contents.orEmpty().mapNotNull { item ->
                item.musicTwoRowItemRenderer?.let { runCatching { NewReleaseAlbumPage.fromMusicTwoRowItemRenderer(it) }.getOrNull() }
            }
        AlbumPage(
            album = albumItem,
            songs = songs,
            otherVersions = relatedAlbums { it.contains("versions", ignoreCase = true) },
            releasesForYou = relatedAlbums { it.contains("releases", true) || it.contains("more from", true) },
            description = description,
            descriptionRuns = descriptionRuns,
        )
    }

    suspend fun albumSongs(
        playlistId: String,
        album: AlbumItem? = null,
        setLogin: Boolean = true,
    ): Result<List<SongItem>> = runCatching {
        val id = playlistId.removePrefix("VL")
        require(id.isNotBlank())
        val response = innerTube.browse(WEB_REMIX, "VL$id", setLogin = setLogin).body<BrowseResponse>()
        readAlbumTracks(response, album, setLogin)
    }

    private suspend fun readAlbumTracks(
        response: BrowseResponse,
        album: AlbumItem?,
        setLogin: Boolean,
    ): List<SongItem> {
        val (first, token) = AlbumPage.songPage(response, album)
        if (token == null) return first
        val songs = first.toMutableList()
        val seen = mutableSetOf<String>()
        var continuation: String? = token
        while (seen.size < 50) {
            val next = continuation ?: break
            if (!seen.add(next)) break
            // A failed later page should not discard the tracks already loaded.
            val page = try {
                innerTube.browse(WEB_REMIX, continuation = next, setLogin = setLogin).body<BrowseResponse>()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                break
            }
            val (more, following) = AlbumPage.songPage(page, album)
            songs.addAll(more)
            continuation = following
        }
        return songs
    }

    suspend fun artist(browseId: String): Result<ArtistPage> = runCatching {
        val response = innerTube.browse(WEB_REMIX, browseId).body<BrowseResponse>()

        fun mapRuns(runs: List<Run>?): List<Run>? = runs?.map { run ->
            Run(
                text = run.text,
                navigationEndpoint = run.navigationEndpoint
            )
        }

        val descriptionRuns = response.contents?.sectionListRenderer?.contents
            ?.firstOrNull { it.musicDescriptionShelfRenderer != null }
            ?.musicDescriptionShelfRenderer?.description?.runs
            ?.let(::mapRuns)
            ?: response.header?.musicImmersiveHeaderRenderer?.description?.runs?.let(::mapRuns)

        ArtistPage(
            artist = ArtistItem(
                id = browseId,
                title = response.header?.musicImmersiveHeaderRenderer?.title?.runs?.firstOrNull()?.text
                    ?: response.header?.musicVisualHeaderRenderer?.title?.runs?.firstOrNull()?.text
                    ?: response.header?.musicHeaderRenderer?.title?.runs?.firstOrNull()?.text!!,
                thumbnail = response.header?.musicImmersiveHeaderRenderer?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl()
                    ?: response.header?.musicVisualHeaderRenderer?.foregroundThumbnail?.musicThumbnailRenderer?.getThumbnailUrl()
                    ?: response.header?.musicDetailHeaderRenderer?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl(),
                channelId = response.header?.musicImmersiveHeaderRenderer?.subscriptionButton?.subscribeButtonRenderer?.channelId,
                playEndpoint = response.contents?.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()
                    ?.tabRenderer?.content?.sectionListRenderer?.contents?.firstOrNull()?.musicShelfRenderer
                    ?.contents?.firstOrNull()?.musicResponsiveListItemRenderer?.overlay?.musicItemThumbnailOverlayRenderer
                    ?.content?.musicPlayButtonRenderer?.playNavigationEndpoint?.watchEndpoint,
                shuffleEndpoint = response.header?.musicImmersiveHeaderRenderer?.playButton?.buttonRenderer?.navigationEndpoint?.watchEndpoint
                    ?: response.contents?.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()?.tabRenderer?.content?.sectionListRenderer
                        ?.contents?.firstOrNull()?.musicShelfRenderer?.contents?.firstOrNull()?.musicResponsiveListItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                radioEndpoint = response.header?.musicImmersiveHeaderRenderer?.startRadioButton?.buttonRenderer?.navigationEndpoint?.watchEndpoint
            ),
            sections = response.contents?.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()
                ?.tabRenderer?.content?.sectionListRenderer?.contents
                ?.mapNotNull(ArtistPage::fromSectionListRendererContent)!!,
            description = descriptionRuns?.joinToString(separator = "") { it.text },
            subscriberCountText = response.header?.musicImmersiveHeaderRenderer?.subscriptionButton2
                ?.subscribeButtonRenderer?.subscriberCountWithSubscribeText.extractCountText()
                ?: response.header?.musicImmersiveHeaderRenderer?.subscriptionButton?.subscribeButtonRenderer
                    ?.longSubscriberCountText.extractCountText()
                ?: response.header?.musicImmersiveHeaderRenderer?.subscriptionButton?.subscribeButtonRenderer
                    ?.shortSubscriberCountText.extractCountText(),
            monthlyListenerCount = response.header?.musicImmersiveHeaderRenderer?.monthlyListenerCount.extractCountText(),
            descriptionRuns = descriptionRuns
        )
    }

    suspend fun artistItems(endpoint: BrowseEndpoint): Result<ArtistItemsPage> = runCatching {
        val response = innerTube.browse(WEB_REMIX, endpoint.browseId, endpoint.params).body<BrowseResponse>()
        val sectionContent = response.contents?.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()
            ?.tabRenderer?.content?.sectionListRenderer?.contents?.firstOrNull()
        
        val gridRenderer = sectionContent?.gridRenderer
        val musicCarouselShelfRenderer = sectionContent?.musicCarouselShelfRenderer
        val musicPlaylistShelfRenderer = sectionContent?.musicPlaylistShelfRenderer
        val musicShelfRenderer = sectionContent?.musicShelfRenderer
        
        when {
            gridRenderer != null -> {
                ArtistItemsPage(
                    title = gridRenderer.header?.gridHeaderRenderer?.title?.runs?.firstOrNull()?.text.orEmpty(),
                    items = gridRenderer.items.mapNotNull {
                        it.musicTwoRowItemRenderer?.let { renderer ->
                            ArtistItemsPage.fromMusicTwoRowItemRenderer(renderer)
                        }
                    },
                    continuation = gridRenderer.continuations?.getContinuation()
                )
            }
            musicCarouselShelfRenderer != null -> {
                ArtistItemsPage(
                    title = musicCarouselShelfRenderer.header?.musicCarouselShelfBasicHeaderRenderer?.title?.runs?.firstOrNull()?.text.orEmpty(),
                    items = musicCarouselShelfRenderer.contents.mapNotNull { content ->
                        content.musicTwoRowItemRenderer?.let { renderer ->
                            ArtistItemsPage.fromMusicTwoRowItemRenderer(renderer)
                        } ?: content.musicResponsiveListItemRenderer?.let { renderer ->
                            ArtistItemsPage.fromMusicResponsiveListItemRenderer(renderer)
                        }
                    },
                    continuation = null
                )
            }
            musicShelfRenderer != null -> {
                ArtistItemsPage(
                    title = musicShelfRenderer.title?.runs?.firstOrNull()?.text 
                        ?: response.header?.musicHeaderRenderer?.title?.runs?.firstOrNull()?.text 
                        ?: "",
                    items = musicShelfRenderer.contents?.getItems()?.mapNotNull {
                        ArtistItemsPage.fromMusicResponsiveListItemRenderer(it)
                    } ?: emptyList(),
                    continuation = musicShelfRenderer.continuations?.getContinuation()
                )
            }
            else -> {
                ArtistItemsPage(
                    title = response.header?.musicHeaderRenderer?.title?.runs?.firstOrNull()?.text ?: "",
                    items = musicPlaylistShelfRenderer?.contents?.getItems()?.mapNotNull {
                        ArtistItemsPage.fromMusicResponsiveListItemRenderer(it)
                    } ?: emptyList(),
                    continuation = musicPlaylistShelfRenderer?.contents?.getContinuation()
                )
            }
        }
    }

    suspend fun artistItemsContinuation(continuation: String): Result<ArtistItemsContinuationPage> = runCatching {
        val response = innerTube.browse(WEB_REMIX, continuation = continuation).body<BrowseResponse>()

        when {
            response.continuationContents?.gridContinuation != null -> {
                val gridContinuation = response.continuationContents.gridContinuation
                val items = gridContinuation.items.mapNotNull {
                    it.musicTwoRowItemRenderer?.let { renderer ->
                        ArtistItemsPage.fromMusicTwoRowItemRenderer(renderer)
                    }
                }
                ArtistItemsContinuationPage(
                    items = items,
                    continuation = if (items.isEmpty()) null else gridContinuation.continuations?.getContinuation()
                )
            }

            response.continuationContents?.musicPlaylistShelfContinuation != null -> {
                val musicPlaylistShelfContinuation = response.continuationContents.musicPlaylistShelfContinuation
                val items = musicPlaylistShelfContinuation.contents.getItems().mapNotNull {
                    ArtistItemsPage.fromMusicResponsiveListItemRenderer(it)
                }
                ArtistItemsContinuationPage(
                    items = items,
                    continuation = if (items.isEmpty()) null else musicPlaylistShelfContinuation.continuations?.getContinuation()
                )
            }

            else -> {
                val continuationItems = response.onResponseReceivedActions?.firstOrNull()
                    ?.appendContinuationItemsAction?.continuationItems
                val items = continuationItems?.getItems()?.mapNotNull {
                    ArtistItemsPage.fromMusicResponsiveListItemRenderer(it)
                } ?: emptyList()
                ArtistItemsContinuationPage(
                    items = items,
                    continuation = if (items.isEmpty()) null else continuationItems?.getContinuation()
                )
            }
        }
    }

    suspend fun playlist(playlistId: String): Result<PlaylistPage> = runCatching {
        val response = innerTube.browse(
            client = WEB_REMIX,
            browseId = "VL$playlistId",
            setLogin = true
        ).body<BrowseResponse>()
        val base = response.contents?.twoColumnBrowseResultsRenderer?.tabs?.firstOrNull()?.tabRenderer?.content?.sectionListRenderer?.contents?.firstOrNull()
        val header = base?.musicResponsiveHeaderRenderer ?: base?.musicEditablePlaylistDetailHeaderRenderer?.header?.musicResponsiveHeaderRenderer

        val editable = base?.musicEditablePlaylistDetailHeaderRenderer != null
        val secondarySectionList = response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer

        var related = secondarySectionList?.contents?.let { parseRelatedItems(it.drop(1)) }

        if (related.isNullOrEmpty()) {
            secondarySectionList?.continuations?.getContinuation()?.let { continuationToken ->
                val continuationResponse = innerTube.browse(
                    client = WEB_REMIX,
                    continuation = continuationToken,
                    setLogin = true
                ).body<BrowseResponse>()

                continuationResponse.continuationContents?.sectionListContinuation?.contents?.let {
                    val parsed = parseRelatedItems(it)
                    if (parsed.isNotEmpty()) {
                        related = parsed
                    }
                }
            }
        }

        PlaylistPage(
            playlist = PlaylistItem(
                id = playlistId,
                title = header?.title?.runs?.firstOrNull()?.text
                    ?: base?.musicEditablePlaylistDetailHeaderRenderer?.header?.musicDetailHeaderRenderer?.title?.runs?.firstOrNull()?.text
                    ?: response.header?.musicDetailHeaderRenderer?.title?.runs?.firstOrNull()?.text
                    ?: error("Missing playlist title"),
                author = header?.straplineTextOne?.runs?.firstOrNull()?.let {
                    Artist(
                        name = it.text,
                        id = it.navigationEndpoint?.browseEndpoint?.browseId
                    )
                },
                songCountText = header?.secondSubtitle?.runs?.firstOrNull()?.text,
                thumbnail = header?.thumbnail?.musicThumbnailRenderer?.thumbnail?.thumbnails?.lastOrNull()?.url,
                playEndpoint = null,
                shuffleEndpoint = header?.buttons?.lastOrNull()?.menuRenderer?.items?.firstOrNull()?.menuNavigationItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                radioEndpoint = header?.buttons?.getOrNull(2)?.menuRenderer?.items?.find {
                    it.menuNavigationItemRenderer?.icon?.iconType == "MIX"
                }?.menuNavigationItemRenderer?.navigationEndpoint?.watchPlaylistEndpoint,
                isEditable = editable
            ),
            songs = response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer
                ?.contents?.firstOrNull()?.musicPlaylistShelfRenderer?.contents?.getItems()?.mapNotNull {
                    PlaylistPage.fromMusicResponsiveListItemRenderer(it)
                } ?: emptyList(),
            songsContinuation = response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer
                ?.contents?.firstOrNull()?.musicPlaylistShelfRenderer?.contents?.getContinuation()
                ?: response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer
                    ?.contents?.firstOrNull()?.musicPlaylistShelfRenderer?.continuations?.getContinuation(),
            continuation = response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer
                ?.continuations?.getContinuation(),
            related = related?.ifEmpty { null }
        )
    }

    private fun parseRelatedItems(contents: List<SectionListRenderer.Content>): List<YTItem> {
        return contents.mapNotNull { content ->
            content.musicCarouselShelfRenderer?.let { renderer ->
                renderer.contents.mapNotNull { it.musicTwoRowItemRenderer }.mapNotNull { RelatedPage.fromMusicTwoRowItemRenderer(it) }
            } ?: content.musicShelfRenderer?.let { renderer ->
                renderer.contents?.getItems()?.mapNotNull { SearchSummaryPage.fromMusicResponsiveListItemRenderer(it) }
            }
        }.flatten()
    }

    suspend fun playlistContinuation(continuation: String): Result<PlaylistContinuationPage> = runCatching {
        val response = innerTube.browse(
            client = WEB_REMIX,
            continuation = continuation,
            setLogin = true
        ).body<BrowseResponse>()

        val mainContents: List<MusicShelfRenderer.Content> = response.continuationContents?.sectionListContinuation?.contents
            ?.mapNotNull { content: SectionListRenderer.Content -> content.musicPlaylistShelfRenderer?.contents }
            ?.flatten()
            ?: emptyList()

        val shelfContents: List<MusicShelfRenderer.Content> =
            response.continuationContents?.musicPlaylistShelfContinuation?.contents ?: emptyList()

        val appendedContents: List<MusicShelfRenderer.Content> = response.onResponseReceivedActions
            ?.firstOrNull()
            ?.appendContinuationItemsAction
            ?.continuationItems
            .orEmpty()

        val allContents = mainContents + shelfContents + appendedContents

        val songs = allContents
            .mapNotNull { content: MusicShelfRenderer.Content -> content.musicResponsiveListItemRenderer }
            .mapNotNull { renderer -> PlaylistPage.fromMusicResponsiveListItemRenderer(renderer) }

        val nextContinuation = if (songs.isEmpty()) null else {
            response.continuationContents
                ?.sectionListContinuation
                ?.continuations
                ?.getContinuation()
                ?: response.continuationContents
                    ?.musicPlaylistShelfContinuation
                    ?.continuations
                    ?.getContinuation()
                ?: response.continuationContents
                    ?.musicShelfContinuation
                    ?.continuations
                    ?.getContinuation()
                ?: response.onResponseReceivedActions
                    ?.firstOrNull()
                    ?.appendContinuationItemsAction
                    ?.continuationItems
                    ?.getContinuation()
        }

        PlaylistContinuationPage(
            songs = songs,
            continuation = nextContinuation
        )
    }

    suspend fun home(continuation: String? = null, params: String? = null): Result<HomePage> = runCatching {
        if (continuation != null) {
            return@runCatching homeContinuation(continuation).getOrThrow()
        }

        val response = innerTube.browse(
            WEB_REMIX,
            browseId = "FEmusic_home",
            params = params,
            setLogin = !cookie.isNullOrBlank(),
        ).body<BrowseResponse>()
        val tabSectionLists = response.contents?.singleColumnBrowseResultsRenderer?.tabs.orEmpty()
            .mapNotNull { it.tabRenderer.content?.sectionListRenderer }
        val sectionLists = (tabSectionLists + listOfNotNull(
            response.contents?.sectionListRenderer,
            response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer,
        )).distinct()
        val sections = sectionLists.flatMap { it.contents.orEmpty() }
            .mapNotNull { HomePage.Section.fromSectionListRendererContent(it) }
            .distinctBy { it.stableKey }
        val chips = sectionLists.firstOrNull()?.header?.chipCloudRenderer?.chips
            ?.mapNotNull { HomePage.Chip.fromChipCloudChipRenderer(it) }
        val continuation = sectionLists.firstNotNullOfOrNull { it.continuations?.getContinuation() }
        HomePage(chips, sections, continuation)
    }

    private suspend fun homeContinuation(continuation: String): Result<HomePage> = runCatching {
        val response =
            innerTube.browse(
                WEB_REMIX,
                continuation = continuation,
                setLogin = !cookie.isNullOrBlank(),
            ).body<BrowseResponse>()
        val sectionContinuation = response.continuationContents?.sectionListContinuation
        val sectionRenderer = response.contents?.sectionListRenderer
            ?: response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer
        val sections = sectionContinuation?.contents ?: sectionRenderer?.contents.orEmpty()
        val nextContinuation = sectionContinuation?.continuations?.getContinuation()
            ?: sectionRenderer?.continuations?.getContinuation()
        HomePage(
            null,
            sections.mapNotNull { HomePage.Section.fromSectionListRendererContent(it) },
            nextContinuation,
        )
    }

    suspend fun explore(continuation: String? = null): Result<ExplorePage> = runCatching {
        val response = innerTube.browse(
            WEB_REMIX,
            browseId = if (continuation == null) "FEmusic_explore" else null,
            continuation = continuation,
            setLogin = !cookie.isNullOrBlank(),
        ).body<BrowseResponse>()
        response.discoveryPage()
    }

    // Charts, Explore and category pages use the same shelves in several different layouts.
    private fun BrowseResponse.discoveryPage(): ExplorePage {
        val continuation = continuationContents?.sectionListContinuation
        val lists = buildList {
            contents?.singleColumnBrowseResultsRenderer?.tabs.orEmpty().mapNotNullTo(this) {
                it.tabRenderer.content?.sectionListRenderer
            }
            contents?.twoColumnBrowseResultsRenderer?.tabs.orEmpty().mapNotNullTo(this) {
                it?.tabRenderer?.content?.sectionListRenderer
            }
            contents?.sectionListRenderer?.let(::add)
            contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer?.let(::add)
        }
        val rows = continuation?.contents ?: lists.flatMap { it.contents.orEmpty() }
        return ExplorePage(
            sections = rows.mapNotNull(HomePage.Section::fromSectionListRendererContent).distinctBy { it.stableKey },
            continuation = continuation?.continuations?.getContinuation()
                ?: lists.firstNotNullOfOrNull { it.continuations?.getContinuation() },
        )
    }

    suspend fun newReleaseAlbums(): Result<List<AlbumItem>> = runCatching {
        val response = innerTube.browse(WEB_REMIX, browseId = "FEmusic_new_releases_albums").body<BrowseResponse>()
        response.contents?.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()?.tabRenderer?.content?.sectionListRenderer?.contents?.firstOrNull()?.gridRenderer?.items
            ?.mapNotNull { it.musicTwoRowItemRenderer }
            ?.mapNotNull(NewReleaseAlbumPage::fromMusicTwoRowItemRenderer)
            .orEmpty()
    }

    suspend fun moodAndGenres(): Result<List<MoodAndGenres>> =
        browse("FEmusic_moods_and_genres", null).map { result ->
            result.items.mapNotNull { group ->
                val tiles = group.items.filterIsInstance<BrowseItem>().map {
                    MoodAndGenres.Item(it.title, it.accentColor, it.browseEndpoint, it.thumbnail)
                }
                if (tiles.isEmpty()) null else MoodAndGenres(group.title ?: "Moods & genres", tiles)
            }
        }

    suspend fun browse(
        browseId: String,
        params: String?,
        setLogin: Boolean = !cookie.isNullOrBlank(),
    ): Result<BrowseResult> = runCatching {
        val response = innerTube.browse(
            WEB_REMIX,
            browseId = browseId,
            params = params,
            setLogin = setLogin,
        ).body<BrowseResponse>()
        BrowseResult(
            title = response.header?.musicHeaderRenderer?.title?.runs?.firstOrNull()?.text,
            items = response.discoveryPage().sections.map { BrowseResult.Item(it.title, it.items) },
        )
    }

    suspend fun library(browseId: String, tabIndex: Int = 0): Result<LibraryPage> = runCatching {
        val response = innerTube.browse(client = WEB_REMIX, browseId = browseId, setLogin = true)
            .body<BrowseResponse>()
        val sectionList = response.contents?.singleColumnBrowseResultsRenderer?.tabs?.getOrNull(tabIndex)
            ?.tabRenderer?.content?.sectionListRenderer
            ?: error("Missing library section")
        val section = sectionList.contents
            ?.firstOrNull { it.gridRenderer != null || it.musicShelfRenderer != null }
            ?: return@runCatching LibraryPage(emptyList(), null)
        val grid = section.gridRenderer
        if (grid != null) {
            val entries = grid.items.mapNotNull(GridRenderer.Item::musicTwoRowItemRenderer)
            val items = entries.mapNotNull { LibraryPage.fromMusicTwoRowItemRenderer(it) }
            LibraryPage(items, grid.continuations?.getContinuation())
        } else {
            val shelf = section.musicShelfRenderer ?: return@runCatching LibraryPage(emptyList(), null)
            val rows = shelf.contents ?: return@runCatching LibraryPage(emptyList(), null)
            val items = rows.getItems().mapNotNull { LibraryPage.fromMusicResponsiveListItemRenderer(it) }
            LibraryPage(items, rows.getContinuation() ?: shelf.continuations?.getContinuation())
        }
    }

    // Reading the playlist does not require a shuffle button, a cover or related songs.
    suspend fun accountPlaylist(id: String): Result<PlaylistContinuationPage> = runCatching {
        val response = innerTube.browse(client = WEB_REMIX, browseId = "VL" + id.removePrefix("VL"), setLogin = true)
            .body<BrowseResponse>()
        val sectionContents = response.contents?.twoColumnBrowseResultsRenderer?.secondaryContents?.sectionListRenderer?.contents
            ?: response.contents?.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()?.tabRenderer?.content?.sectionListRenderer?.contents
            ?: error("Missing playlist")
        val playlistShelf = sectionContents.firstNotNullOfOrNull { it.musicPlaylistShelfRenderer }
        val musicShelf = sectionContents.firstNotNullOfOrNull { it.musicShelfRenderer }
        val rows = when {
            playlistShelf != null -> playlistShelf.contents
            musicShelf != null -> musicShelf.contents.orEmpty()
            else -> error("Missing playlist")
        }
        val songs = rows.getItems().mapNotNull { PlaylistPage.fromMusicResponsiveListItemRenderer(it) }
        check(rows.isEmpty() || songs.isNotEmpty())
        val next = rows.getContinuation()
            ?: playlistShelf?.continuations?.getContinuation()
            ?: musicShelf?.continuations?.getContinuation()
        PlaylistContinuationPage(songs, next)
    }

    suspend fun accountChannels(continuation: String?) = runCatching {
        val response = innerTube.browse(
            client = WEB, browseId = if (continuation == null) "FEchannels" else null,
            continuation = continuation, setLogin = true,
        ).body<JsonObject>()
        YouTubeWebApi.parseChannels(response)
    }

    suspend fun libraryContinuation(continuation: String) = runCatching {
        val response = innerTube.browse(
            client = WEB_REMIX,
            continuation = continuation,
            setLogin = true
        ).body<BrowseResponse>()

        val contents = response.continuationContents

        when {
            contents?.gridContinuation != null -> {
                LibraryContinuationPage(
                    items = contents.gridContinuation.items
                        .mapNotNull (GridRenderer.Item::musicTwoRowItemRenderer)
                        .mapNotNull { LibraryPage.fromMusicTwoRowItemRenderer(it) },
                    continuation = contents.gridContinuation.continuations?.getContinuation()
                )
            }

            else -> {
                val shelf = contents?.musicShelfContinuation
                LibraryContinuationPage(
                    items = shelf?.contents.orEmpty()
                        .mapNotNull(MusicShelfRenderer.Content::musicResponsiveListItemRenderer)
                        .mapNotNull { LibraryPage.fromMusicResponsiveListItemRenderer(it) },
                    continuation = shelf?.continuations?.getContinuation()
                )
            }
        }
    }

    suspend fun libraryRecentActivity(): Result<LibraryPage> = runCatching {
        val continuation = LibraryFilter.FILTER_RECENT_ACTIVITY.value

        val response = innerTube.browse(
            client = WEB_REMIX,
            continuation = continuation,
            setLogin = true
        ).body<BrowseResponse>()

        val gridItems = response.continuationContents?.sectionListContinuation?.contents?.firstOrNull()
            ?.gridRenderer?.items
        
        if (gridItems == null) {
            return@runCatching LibraryPage(
                items = emptyList(),
                continuation = null
            )
        }
        
        val items = gridItems.mapNotNull {
            it.musicTwoRowItemRenderer?.let { renderer ->
                LibraryPage.fromMusicTwoRowItemRenderer(renderer)
            }
        }.toMutableList()

        /*
         * We need to fetch the artist page when accessing the library because it allows to have
         * a proper playEndpoint, which is needed to correctly report the playing indicator in
         * the home page.
         *
         * Despite this, we need to use the old thumbnail because it's the proper format for a
         * square picture, which is what we need.
         */
        items.forEachIndexed { index, item ->
            if (item is ArtistItem) {
                artist(item.id).getOrNull()?.artist?.let { fetchedArtist ->
                    items[index] = fetchedArtist.copy(thumbnail = item.thumbnail)
                }
            }
        }

        LibraryPage(
            items = items,
            continuation = null
        )
    }

    suspend fun getChartsPage(continuation: String? = null): Result<ChartsPage> = runCatching {
        val response = innerTube.browse(
            client = WEB_REMIX,
            browseId = if (continuation == null) "FEmusic_charts" else null,
            continuation = continuation,
            setLogin = !cookie.isNullOrBlank(),
        ).body<BrowseResponse>().discoveryPage()
        ChartsPage(response.sections.map { section ->
            val type = when {
                section.title.contains("Trending", ignoreCase = true) -> ChartsPage.ChartType.TRENDING
                section.title.contains("Top", ignoreCase = true) -> ChartsPage.ChartType.TOP
                else -> ChartsPage.ChartType.GENRE
            }
            ChartsPage.ChartSection(section.title, section.items, type, section.endpoint)
        }, response.continuation)
    }

    suspend fun musicHistory() = runCatching {
        val response = innerTube.browse(
            client = WEB_REMIX,
            browseId = "FEmusic_history",
            setLogin = true
        ).body<BrowseResponse>()
        val contents = checkNotNull(response.contents) { "Missing music history" }

        HistoryPage(
            sections = contents.singleColumnBrowseResultsRenderer?.tabs?.firstOrNull()
                ?.tabRenderer?.content?.sectionListRenderer?.contents
                ?.mapNotNull {
                    it.musicShelfRenderer?.let { musicShelfRenderer ->
                        HistoryPage.fromMusicShelfRenderer(musicShelfRenderer)
                    }
                }
        )
    }

    fun hasLoginCookie(value: String) = sessionSigningValue(value) != null

    suspend fun likeVideo(videoId: String, like: Boolean, session: String? = cookie): Result<Unit> = runCatching {
        val response = innerTube.rateVideo(videoId, like, checkNotNull(session))
        checkRatingResponse(response.body<JsonObject>())
    }

    suspend fun dislikeVideo(videoId: String, session: String) = runCatching {
        val response = innerTube.rateVideo(videoId, false, session, dislike = true)
        checkRatingResponse(response.body<JsonObject>())
    }

    suspend fun likePlaylist(playlistId: String, like: Boolean) = runCatching {
        if (like)
            innerTube.likePlaylist(WEB_REMIX, playlistId)
        else
            innerTube.unlikePlaylist(WEB_REMIX, playlistId)
    }

    suspend fun subscribeChannel(channelId: String, subscribe: Boolean) = runCatching {
        if (subscribe)
            innerTube.subscribeChannel(WEB_REMIX, channelId)
        else
            innerTube.unsubscribeChannel(WEB_REMIX, channelId)
    }

    suspend fun getChannelId(browseId: String): String {
        artist(browseId).onSuccess {
            return it.artist.channelId ?: ""
        }
        return ""
    }

    suspend fun addToPlaylist(playlistId: String, videoId: String) = runCatching {
        innerTube.addToPlaylist(WEB_REMIX, playlistId, videoId)
    }

    suspend fun addPlaylistToPlaylist(playlistId: String, addPlaylistId: String) = runCatching {
        innerTube.addPlaylistToPlaylist(WEB_REMIX, playlistId, addPlaylistId)
    }

    suspend fun removeFromPlaylist(playlistId: String, videoId: String, setVideoId: String) = runCatching {
        innerTube.removeFromPlaylist(WEB_REMIX, playlistId, videoId, setVideoId)
    }

    suspend fun moveSongPlaylist(playlistId: String, setVideoId: String, successorSetVideoId: String?) = runCatching {
        innerTube.moveSongPlaylist(WEB_REMIX, playlistId, setVideoId, successorSetVideoId)
    }

    fun createPlaylist(title: String) = runBlocking {
        innerTube.createPlaylist(WEB_REMIX, title).body<CreatePlaylistResponse>().playlistId
    }

    suspend fun renamePlaylist(playlistId: String, name: String) = runCatching {
        innerTube.renamePlaylist(WEB_REMIX, playlistId, name)
    }

    suspend fun uploadCustomThumbnailLink(playlistId: String, image: ByteArray) = runCatching {
        val uploadUrl = innerTube.getUploadCustomThumbnailLink(WEB_REMIX, image.size).headers["x-guploader-uploadid"]
        val blobReq = innerTube.uploadCustomThumbnail(
            WEB_REMIX,
            uploadUrl!!,
            image
        )
        val blobId = Json.decodeFromString<ImageUploadResponse>(blobReq.bodyAsText()).encryptedBlobId
        innerTube.setThumbnailPlaylist(WEB_REMIX, playlistId, blobId).body<EditPlaylistResponse>().newHeader?.musicEditablePlaylistDetailHeaderRenderer?.header?.musicResponsiveHeaderRenderer?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl()
    }

    suspend fun removeThumbnailPlaylist(playlistId: String) = runCatching {
        innerTube.removeThumbnailPlaylist(WEB_REMIX, playlistId).body<EditPlaylistResponse>().newHeader?.musicEditablePlaylistDetailHeaderRenderer?.header?.musicResponsiveHeaderRenderer?.thumbnail?.musicThumbnailRenderer?.getThumbnailUrl()
    }

    suspend fun deletePlaylist(playlistId: String) = runCatching {
        innerTube.deletePlaylist(WEB_REMIX, playlistId)
    }

    suspend fun player(videoId: String, playlistId: String? = null, client: YouTubeClient, signatureTimestamp: Int? = null, poToken: String? = null): Result<PlayerResponse> = runCatching {
        innerTube.player(client, videoId, playlistId, signatureTimestamp, poToken).body<PlayerResponse>()
    }

    suspend fun registerPlayback(playlistId: String? = null, playbackTracking: String) = runCatching {
        val cpn = (1..16).map {
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"[Random.Default.nextInt(
                0,
                64
            )]
        }.joinToString("")

        val playbackUrl = playbackTracking.replace(
            "https://s.youtube.com",
            "https://music.youtube.com",
        )

        innerTube.registerPlayback(
            url = playbackUrl,
            playlistId = playlistId,
            cpn = cpn
        )
    }

    suspend fun next(endpoint: WatchEndpoint, continuation: String? = null): Result<NextResult> = runCatching {
        val response = innerTube.next(
            WEB_REMIX,
            endpoint.videoId,
            endpoint.playlistId,
            endpoint.playlistSetVideoId,
            endpoint.index,
            endpoint.params,
            continuation).body<NextResponse>()
        val playlistPanelRenderer = response.continuationContents?.playlistPanelContinuation
            ?: response.contents.singleColumnMusicWatchNextResultsRenderer?.tabbedRenderer
                ?.watchNextTabbedResultsRenderer?.tabs?.firstOrNull()?.tabRenderer?.content?.musicQueueRenderer
                ?.content?.playlistPanelRenderer
            ?: throw IllegalStateException("Empty next playlist panel")
        val title = response.contents.singleColumnMusicWatchNextResultsRenderer?.tabbedRenderer
            ?.watchNextTabbedResultsRenderer?.tabs?.firstOrNull()?.tabRenderer?.content?.musicQueueRenderer
            ?.header?.musicQueueHeaderRenderer?.subtitle?.runs?.firstOrNull()?.text
        val items = playlistPanelRenderer.contents.mapNotNull { content ->
            content.playlistPanelVideoRenderer
                ?.let(NextPage::fromPlaylistPanelVideoRenderer)
                ?.let { it to content.playlistPanelVideoRenderer.selected }
        }
        val songs = items.map { it.first }
        val currentIndex = items.indexOfFirst { it.second }.takeIf { it != -1 }
        val lyricsEp = response.contents.singleColumnMusicWatchNextResultsRenderer?.tabbedRenderer
            ?.watchNextTabbedResultsRenderer?.tabs?.getOrNull(1)?.tabRenderer?.endpoint?.browseEndpoint
        val relatedEp = response.contents.singleColumnMusicWatchNextResultsRenderer?.tabbedRenderer
            ?.watchNextTabbedResultsRenderer?.tabs?.getOrNull(2)?.tabRenderer?.endpoint?.browseEndpoint

        // Load automix items cleanly without discarding primary songs if automix lookup fails
        val automixEndpoint = playlistPanelRenderer.contents.lastOrNull()
            ?.automixPreviewVideoRenderer?.content?.automixPlaylistVideoRenderer
            ?.navigationEndpoint?.watchPlaylistEndpoint
        if (automixEndpoint != null) {
            val autoResult = next(automixEndpoint).getOrNull()
            if (autoResult != null) {
                return@runCatching autoResult.copy(
                    title = title ?: autoResult.title,
                    items = (songs + autoResult.items).distinctBy { it.id },
                    lyricsEndpoint = lyricsEp ?: autoResult.lyricsEndpoint,
                    relatedEndpoint = relatedEp ?: autoResult.relatedEndpoint,
                    currentIndex = currentIndex,
                    endpoint = automixEndpoint,
                )
            }
        }
        NextResult(
            title = title,
            items = songs,
            currentIndex = currentIndex,
            lyricsEndpoint = lyricsEp,
            relatedEndpoint = relatedEp,
            continuation = playlistPanelRenderer.continuations?.getContinuation(),
            endpoint = endpoint
        )
    }

    suspend fun lyrics(endpoint: BrowseEndpoint): Result<String?> = runCatching {
        val response = innerTube.browse(WEB_REMIX, endpoint.browseId, endpoint.params).body<BrowseResponse>()
        response.contents?.sectionListRenderer?.contents
            ?.firstOrNull { it.musicDescriptionShelfRenderer != null }
            ?.musicDescriptionShelfRenderer?.description?.runs
            ?.joinToString(separator = "") { it.text }
    }

    suspend fun related(endpoint: BrowseEndpoint): Result<RelatedPage> = runCatching {
        val response = innerTube.browse(WEB_REMIX, endpoint.browseId).body<BrowseResponse>()
        val songs = mutableListOf<SongItem>()
        val albums = mutableListOf<AlbumItem>()
        val artists = mutableListOf<ArtistItem>()
        val playlists = mutableListOf<PlaylistItem>()

        fun addItem(item: YTItem, renderer: MusicResponsiveListItemRenderer?) {
            when (item) {
                is SongItem -> songs.add(item)
                is AlbumItem -> albums.add(item)
                is ArtistItem -> artists.add(item)
                is PlaylistItem -> playlists.add(item)
                else -> Unit
            }
        }

        response.contents?.sectionListRenderer?.contents?.forEach { sectionContent ->
            // Music Carousel
            sectionContent.musicCarouselShelfRenderer?.contents?.forEach { content ->
                val item = content.musicResponsiveListItemRenderer?.let(RelatedPage.Companion::fromMusicResponsiveListItemRenderer)
                    ?: content.musicTwoRowItemRenderer?.let(RelatedPage.Companion::fromMusicTwoRowItemRenderer)
                if (item != null) {
                    addItem(item, content.musicResponsiveListItemRenderer)
                }
            }

            // Music Shelf
            sectionContent.musicShelfRenderer?.contents?.forEach { content ->
                val item = content.musicResponsiveListItemRenderer?.let(RelatedPage.Companion::fromMusicResponsiveListItemRenderer)
                if (item != null) {
                    addItem(item, content.musicResponsiveListItemRenderer)
                }
            }

            // Item Section
            sectionContent.itemSectionRenderer?.contents?.forEach { content ->
                val item = content.musicResponsiveListItemRenderer?.let(RelatedPage.Companion::fromMusicResponsiveListItemRenderer)
                if (item != null) {
                    addItem(item, content.musicResponsiveListItemRenderer)
                }
            }
        }
        RelatedPage(songs, albums, artists, playlists)
    }

    suspend fun queue(videoIds: List<String>? = null, playlistId: String? = null): Result<List<SongItem>> = runCatching {
        if (videoIds != null) {
            assert(videoIds.size <= MAX_GET_QUEUE_SIZE) // Max video limit
        }
        innerTube.getQueue(WEB_REMIX, videoIds, playlistId).body<GetQueueResponse>().queueDatas
            .mapNotNull {
                it.content.playlistPanelVideoRenderer?.let { renderer ->
                    NextPage.fromPlaylistPanelVideoRenderer(renderer)
                }
            }
    }

    suspend fun transcript(videoId: String): Result<String> = runCatching {
        val response = innerTube.getTranscript(WEB, videoId).body<GetTranscriptResponse>()
        response.actions?.firstOrNull()?.updateEngagementPanelAction?.content?.transcriptRenderer?.body?.transcriptBodyRenderer?.cueGroups?.joinToString(separator = "\n") { group ->
            val time = group.transcriptCueGroupRenderer.cues[0].transcriptCueRenderer.startOffsetMs
            val text = group.transcriptCueGroupRenderer.cues[0].transcriptCueRenderer.cue.simpleText
                .trim('♪')
                .trim(' ')
            "[%02d:%02d.%03d]$text".format(time / 60000, (time / 1000) % 60, time % 1000)
        }!!
    }

    suspend fun visitorData(): Result<String> = runCatching {
        Json.parseToJsonElement(innerTube.getSwJsData().bodyAsText().substring(5))
            .jsonArray[0]
            .jsonArray[2]
            .jsonArray.first {
                (it as? JsonPrimitive)?.contentOrNull?.let { candidate ->
                    VISITOR_DATA_REGEX.containsMatchIn(candidate)
                } ?: false
            }
            .jsonPrimitive.content
    }

    suspend fun accountInfo(): Result<AccountInfo> = runCatching {
        innerTube.accountMenu(WEB_REMIX).body<AccountMenuResponse>()
            .actions[0].openPopupAction.popup.multiPageMenuRenderer
            .header?.activeAccountHeaderRenderer
            ?.toAccountInfo()!!
    }

    suspend fun feedback(tokens: List<String>): Result<Boolean> = runCatching {
        innerTube.feedback(WEB_REMIX, tokens).body<FeedbackResponse>().feedbackResponses.all { it.isProcessed }
    }

    /**
     * Add a song to library by fetching fresh feedback tokens from the next endpoint
     * This is more reliable than using cached tokens which might be stale
     */
    suspend fun addSongToLibrary(videoId: String): Result<Boolean> = runCatching {
        // Get fresh song data with menu tokens using next endpoint
        val nextResult = next(WatchEndpoint(videoId = videoId)).getOrThrow()
        val song = nextResult.items.find { it.id == videoId }
            ?: throw Exception("Song not found in next response")
        
        val addToken = song.libraryAddToken
            ?: throw Exception("Add to library token not available")
        
        feedback(listOf(addToken)).getOrThrow()
    }

    /**
     * Remove a song from library by fetching fresh feedback tokens from the next endpoint
     */
    suspend fun removeSongFromLibrary(videoId: String): Result<Boolean> = runCatching {
        // Get fresh song data with menu tokens using next endpoint
        val nextResult = next(WatchEndpoint(videoId = videoId)).getOrThrow()
        val song = nextResult.items.find { it.id == videoId }
            ?: throw Exception("Song not found in next response")
        
        val removeToken = song.libraryRemoveToken
            ?: throw Exception("Remove from library token not available")
        
        feedback(listOf(removeToken)).getOrThrow()
    }

    /**
     * Toggle song library status - adds if not in library, removes if in library
     * Uses fresh tokens fetched from the API for reliability
     */
    suspend fun toggleSongLibrary(videoId: String, addToLibrary: Boolean): Result<Boolean> = runCatching {
        if (addToLibrary) {
            addSongToLibrary(videoId).getOrThrow()
        } else {
            removeSongFromLibrary(videoId).getOrThrow()
        }
    }

    suspend fun getMediaInfo(videoId: String): Result<MediaInfo> = runCatching {
        return innerTube.getMediaInfo(videoId)
    }

    @JvmInline
    value class SearchFilter(val value: String) {
        companion object {
            val FILTER_SONG = SearchFilter("EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D")
            val FILTER_VIDEO = SearchFilter("EgWKAQIQAWoKEAkQChAFEAMQBA%3D%3D")
            val FILTER_ALBUM = SearchFilter("EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D")
            val FILTER_ARTIST = SearchFilter("EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D")
            val FILTER_FEATURED_PLAYLIST = SearchFilter("EgeKAQQoADgBagwQDhAKEAMQBRAJEAQ%3D")
            val FILTER_COMMUNITY_PLAYLIST = SearchFilter("EgeKAQQoAEABagoQAxAEEAoQCRAF")
        }
    }

    @JvmInline
    value class LibraryFilter(val value: String) {
        companion object {
            val FILTER_RECENT_ACTIVITY = LibraryFilter("4qmFsgIrEhdGRW11c2ljX2xpYnJhcnlfbGFuZGluZxoQZ2dNR0tnUUlCaEFCb0FZQg%3D%3D")
            val FILTER_RECENTLY_PLAYED = LibraryFilter("4qmFsgIrEhdGRW11c2ljX2xpYnJhcnlfbGFuZGluZxoQZ2dNR0tnUUlCUkFCb0FZQg%3D%3D")
            val FILTER_PLAYLISTS_ALPHABETICAL = LibraryFilter("4qmFsgIrEhdGRW11c2ljX2xpa2VkX3BsYXlsaXN0cxoQZ2dNR0tnUUlBUkFBb0FZQg%3D%3D")
            val FILTER_PLAYLISTS_RECENTLY_SAVED = LibraryFilter("4qmFsgIrEhdGRW11c2ljX2xpa2VkX3BsYXlsaXN0cxoQZ2dNR0tnUUlBQkFCb0FZQg%3D%3D")
        }
    }

    const val MAX_GET_QUEUE_SIZE = 1000

    private val VISITOR_DATA_REGEX = Regex("^Cg[t|s]")

    fun getNewPipeStreamUrls(videoId: String): List<Pair<Int, String>> {
        return NewPipeExtractor.newPipePlayer(videoId)
    }

    suspend fun newPipePlayer(
        videoId: String,
        tempRes: PlayerResponse,
    ): PlayerResponse? {
        if (tempRes.playabilityStatus.status != "OK") {
            return null
        }

        val streamsList = getNewPipeStreamUrls(videoId)
        if (streamsList.isEmpty()) return null

        val decodedSigResponse = tempRes.copy(
            streamingData = tempRes.streamingData?.copy(
                formats = tempRes.streamingData.formats?.map { format ->
                    format.copy(
                        url = streamsList.find { it.first == format.itag }?.second ?: format.url,
                    )
                },
                adaptiveFormats = tempRes.streamingData.adaptiveFormats.map { adaptiveFormat ->
                    adaptiveFormat.copy(
                        url = streamsList.find { it.first == adaptiveFormat.itag }?.second ?: adaptiveFormat.url,
                    )
                },
            ),
        )

        val urlList = (
            decodedSigResponse.streamingData?.adaptiveFormats?.mapNotNull { it.url }?.toMutableList() ?: mutableListOf()
        ).apply {
            decodedSigResponse.streamingData?.formats?.mapNotNull { it.url }?.let { addAll(it) }
        }

        return if (urlList.isNotEmpty()) {
            decodedSigResponse
        } else {
            null
        }
    }

    suspend fun comments(videoId: String, newest: Boolean = false): Result<Pair<List<CommentThreadRenderer>, String?>> = runCatching {
        val response = innerTube.next(YouTubeClient.WEB, videoId, null, null, null, null, null).body<NextResponse>()
        
        // Find comment continuation token from engagementPanels (Primary location for YouTube Music/some WEB videos)
        val commentsPanel = response.engagementPanels?.firstOrNull { 
            it.engagementPanelSectionListRenderer?.panelIdentifier == "engagement-panel-comments-section"
        }
        val tokenFromEngagementPanels = commentsPanel?.engagementPanelSectionListRenderer?.content?.sectionListRenderer?.contents
            ?.mapNotNull { it.itemSectionRenderer }
            ?.flatMap { it.contents.orEmpty() }
            ?.mapNotNull { it?.continuationItemRenderer }
            ?.firstOrNull()?.continuationEndpoint?.continuationCommand?.token


        val contentList = response.contents.twoColumnWatchNextResults?.results?.results?.content

        // We MUST prioritize the standard WEB comment section tokenizer to unlock nested replies!
        // Engagement panels are tailored for YouTube Music which natively disables nested replies.
        val token =
            // Path 1: direct continuationItemRenderer in the content list
            contentList?.mapNotNull { it?.continuationItemRenderer }
                ?.firstOrNull()
                ?.continuationEndpoint?.continuationCommand?.token
            // Path 2: fallback — inside an itemSectionRenderer's contents
                ?: contentList?.mapNotNull { it?.itemSectionRenderer }
                    ?.flatMap { it.contents.orEmpty() }
                    ?.mapNotNull { it?.continuationItemRenderer }
                    ?.firstOrNull()
                    ?.continuationEndpoint?.continuationCommand?.token
            // Path 3: Fallback strictly to engagement panels only if WEB fails
                ?: tokenFromEngagementPanels
                ?: throw Exception("No comment continuation token found for videoId=$videoId")


        if (!newest) return@runCatching commentContinuation(token).getOrThrow()
        val data = innerTube.next(WEB, null, null, null, null, null, token).body<JsonObject>()
        val sorted = commentSortToken(data) ?: error("Newest comments unavailable")
        commentContinuation(sorted).getOrThrow()
    }

    private fun commentSortToken(value: kotlinx.serialization.json.JsonElement): String? = when (value) {
        is JsonObject -> {
            val menu = value["sortFilterSubMenuRenderer"] as? JsonObject
            val options = menu?.get("subMenuItems") as? kotlinx.serialization.json.JsonArray
            val newest = options?.getOrNull(1) as? JsonObject
            val endpoint = newest?.get("serviceEndpoint") as? JsonObject
            val command = endpoint?.get("continuationCommand") as? JsonObject
            (command?.get("token") as? JsonPrimitive)?.contentOrNull ?: value.values.firstNotNullOfOrNull(::commentSortToken)
        }
        is kotlinx.serialization.json.JsonArray -> value.firstNotNullOfOrNull(::commentSortToken)
        else -> null
    }

    suspend fun commentContinuation(continuationToken: String): Result<Pair<List<CommentThreadRenderer>, String?>> = runCatching {
        val response = innerTube.next(YouTubeClient.WEB, null, null, null, null, null, continuationToken).body<CommentResponse>()
        val endpoints = response.onResponseReceivedEndpoints.orEmpty()
        val continuationItems = endpoints.flatMap { endpoint ->
            endpoint.reloadContinuationItemsCommand?.continuationItems.orEmpty() +
            endpoint.appendContinuationItemsAction?.continuationItems.orEmpty()
        }

        // 1. Extract Legacy comments
        val legacyComments = continuationItems.mapNotNull { it.commentThreadRenderer }
            .filter { it.comment?.commentRenderer != null || it.commentViewModel?.commentViewModel != null }

        // Use a safe key extraction that prioritizes the renderer's ID, then the viewport ID, then fallback to index
        val legacyCommentsMap = legacyComments.associateBy { thread ->
            thread.comment?.commentRenderer?.commentId 
                ?: thread.commentViewModel?.commentViewModel?.commentId
                ?: "legacy-${thread.hashCode()}"
        }

        // 2. Extract Framework-based comments
        val mutations = response.frameworkUpdates?.entityBatchUpdate?.mutations.orEmpty()
        val toolbarMap = mutations.mapNotNull { it.payload?.engagementToolbarStateEntityPayload }.associateBy { it.key }
        val surfaceMap = mutations.mapNotNull { it.payload?.engagementToolbarSurfaceEntityPayload }.associateBy { it.key }

        val commentsFromFramework = mutations.mapNotNull { mutation ->
            mutation.payload?.commentEntityPayload?.let { payload ->
                val toolbarKey = payload.properties?.toolbarStateKey
                val surfaceKey = payload.properties?.toolbarSurfaceKey
                val toolbarState = toolbarMap[toolbarKey]
                val surface = surfaceMap[surfaceKey]
                val likeCount = payload.toolbar?.likeCountNotliked
                    ?: surface?.toolbar?.likeCountNotliked
                    ?: "0"
                val replyCount = payload.toolbar?.replyCount
                    ?: surface?.toolbar?.replyCount
                    ?: "0"
                    
                val commentId = payload.properties?.commentId ?: "framework-${mutation.hashCode()}"
                val legacyMatch = legacyCommentsMap[commentId]

                CommentThreadRenderer(
                    comment = CommentThreadRenderer.Comment(
                        commentRenderer = app.mooziac.innertube.models.comment.CommentRenderer(
                            authorText = app.mooziac.innertube.models.Runs(
                                runs = listOf(app.mooziac.innertube.models.Run(text = payload.author?.displayName ?: "Unknown", navigationEndpoint = null))
                            ),
                            authorThumbnail = app.mooziac.innertube.models.Thumbnails(
                                thumbnails = listOf(app.mooziac.innertube.models.Thumbnail(url = payload.author?.avatarThumbnailUrl ?: "", width = 0, height = 0))
                            ),
                            contentText = app.mooziac.innertube.models.Runs(
                                runs = listOf(app.mooziac.innertube.models.Run(text = payload.properties?.content?.content ?: "", navigationEndpoint = null))
                            ),
                            publishedTimeText = app.mooziac.innertube.models.Runs(
                                runs = listOf(app.mooziac.innertube.models.Run(text = payload.properties?.publishedTime ?: "", navigationEndpoint = null))
                            ),
                            commentId = commentId,
                            voteCount = app.mooziac.innertube.models.Runs(
                                runs = listOf(app.mooziac.innertube.models.Run(text = likeCount, navigationEndpoint = null))
                            ),
                            voteStatus = when (toolbarState?.likeState) {
                                "TOOLBAR_LIKE_STATE_LIKE" -> "UPVOTE"
                                "TOOLBAR_LIKE_STATE_INDIFFERENT" -> "INDIFFERENT"
                                else -> "INDIFFERENT"
                            },
                            pinnedCommentBadge = payload.properties?.pinnedText ?: legacyMatch?.comment?.commentRenderer?.pinnedCommentBadge,
                            hearted = toolbarState?.heartState == "TOOLBAR_HEART_STATE_HEARTED",
                            replyCount = replyCount.toIntOrNull() ?: 0
                        )
                    ),
                    replies = legacyMatch?.replies
                )
            }
        }

        // 3. Extract Next Token (Exhaustive Search)
        val nextToken = continuationItems.mapNotNull { item ->
            item.continuationItemRenderer?.let { renderer ->
                renderer.continuationEndpoint?.continuationCommand?.token
                    ?: renderer.button?.buttonRenderer?.command?.let { null }
                    ?: renderer.button?.buttonRenderer?.navigationEndpoint?.let { null }
            }
        }.firstOrNull()
            ?: endpoints.mapNotNull { endpoint ->
                endpoint.appendContinuationItemsAction?.continuationItems?.mapNotNull { it.continuationItemRenderer?.continuationEndpoint?.continuationCommand?.token }
            }.flatten().firstOrNull()
        
        // Merge Legacy and Framework comments
        val frameworkCommentsMap = commentsFromFramework.associateBy { it.comment?.commentRenderer?.commentId }
        val allIds = (legacyCommentsMap.keys + frameworkCommentsMap.keys).filterNotNull().distinct()

        val comments = allIds.mapNotNull { id ->
            val legacy = legacyCommentsMap[id]
            val modern = frameworkCommentsMap[id]

            // Always prioritize the modern framework model because YouTube migrated text content exclusively to it.
            // We've already injected `legacy.replies` into `modern` above.
            if (modern != null) {
                modern
            } else {
                legacy
            }
        }.distinctBy { it.comment?.commentRenderer?.commentId ?: it.hashCode() }
        

        Pair(comments, nextToken)
    }

    suspend fun commentReplies(replyToken: String): Result<Pair<List<app.mooziac.innertube.models.comment.CommentRenderer>, String?>> = runCatching {
        val response = innerTube.next(YouTubeClient.WEB, null, null, null, null, null, replyToken).body<CommentResponse>()
        
        val endpoints = response.onResponseReceivedEndpoints.orEmpty()
        val continuationItems = endpoints.flatMap { endpoint ->
            endpoint.reloadContinuationItemsCommand?.continuationItems.orEmpty() +
            endpoint.appendContinuationItemsAction?.continuationItems.orEmpty()
        }

        // 1. Extract Legacy replies
        val legacyReplies = continuationItems.mapNotNull { it.commentRenderer ?: it.commentThreadRenderer?.comment?.commentRenderer }

        // 2. Extract Framework-based replies
        val mutations = response.frameworkUpdates?.entityBatchUpdate?.mutations.orEmpty()
        
        val toolbarMap = mutations.mapNotNull { it.payload?.engagementToolbarStateEntityPayload }.associateBy { it.key }
        val surfaceMap = mutations.mapNotNull { it.payload?.engagementToolbarSurfaceEntityPayload }.associateBy { it.key }

        val frameworkReplies = mutations.mapNotNull { mutation ->
            mutation.payload?.commentEntityPayload?.let { payload ->
                val toolbarKey = payload.properties?.toolbarStateKey
                val surfaceKey = payload.properties?.toolbarSurfaceKey
                val toolbarState = toolbarMap[toolbarKey]
                val surface = surfaceMap[surfaceKey]
                val likeCount = payload.toolbar?.likeCountNotliked
                    ?: surface?.toolbar?.likeCountNotliked
                    ?: "0"

                app.mooziac.innertube.models.comment.CommentRenderer(
                    authorText = app.mooziac.innertube.models.Runs(
                        runs = listOf(app.mooziac.innertube.models.Run(text = payload.author?.displayName ?: "Unknown", navigationEndpoint = null))
                    ),
                    authorThumbnail = app.mooziac.innertube.models.Thumbnails(
                        thumbnails = listOf(app.mooziac.innertube.models.Thumbnail(url = payload.author?.avatarThumbnailUrl ?: "", width = 0, height = 0))
                    ),
                    contentText = app.mooziac.innertube.models.Runs(
                        runs = listOf(app.mooziac.innertube.models.Run(text = payload.properties?.content?.content ?: "", navigationEndpoint = null))
                    ),
                    publishedTimeText = app.mooziac.innertube.models.Runs(
                        runs = listOf(app.mooziac.innertube.models.Run(text = payload.properties?.publishedTime ?: "", navigationEndpoint = null))
                    ),
                    commentId = payload.properties?.commentId ?: "reply-${mutation.hashCode()}",
                    voteCount = app.mooziac.innertube.models.Runs(
                        runs = listOf(app.mooziac.innertube.models.Run(text = likeCount, navigationEndpoint = null))
                    ),
                    voteStatus = when (toolbarState?.likeState) {
                        "TOOLBAR_LIKE_STATE_LIKE" -> "UPVOTE"
                        "TOOLBAR_LIKE_STATE_INDIFFERENT" -> "INDIFFERENT"
                        else -> "INDIFFERENT"
                    }
                )
            }
        }

        val allRepliesMap = legacyReplies.associateBy { it.commentId }
        val allFrameworkRepliesMap = frameworkReplies.associateBy { it.commentId }
        val allIds = (allRepliesMap.keys + allFrameworkRepliesMap.keys).filterNotNull().distinct()

        val mergedReplies = allIds.mapNotNull { id ->
            val legacy = allRepliesMap[id]
            val modern = allFrameworkRepliesMap[id]

            if (legacy != null && modern != null) {
                legacy.copy(
                    voteCount = modern.voteCount ?: legacy.voteCount,
                    voteStatus = modern.voteStatus ?: legacy.voteStatus,
                    replyCount = modern.replyCount ?: legacy.replyCount
                )
            } else {
                modern ?: legacy
            }
        }.distinctBy { it.commentId ?: it.hashCode() }
        
        // 3. Extract Next Token (Exhaustive Search for Replies)
        val nextToken = continuationItems.mapNotNull { item ->
            item.continuationItemRenderer?.let { renderer ->
                renderer.continuationEndpoint?.continuationCommand?.token
                    ?: renderer.button?.buttonRenderer?.command?.continuationCommand?.token
                    ?: renderer.button?.buttonRenderer?.navigationEndpoint?.continuationCommand?.token
            }
        }.firstOrNull()
            ?: endpoints.mapNotNull { endpoint ->
                endpoint.appendContinuationItemsAction?.continuationItems?.mapNotNull { it.continuationItemRenderer?.continuationEndpoint?.continuationCommand?.token }
            }.flatten().firstOrNull()

        Pair(mergedReplies, nextToken)
    }

    suspend fun ytFeed(
        browseId: String = "FEwhat_to_watch",
        params: String? = null,
        continuation: String? = null,
    ): Result<YtVideoFeed> = runCatching {
        if (visitorData.isNullOrBlank()) {
            refreshVisitorData()
        }
        val json = innerTube.browse(
            client = WEB,
            browseId = if (continuation == null) browseId else null,
            params = params,
            continuation = continuation,
            setLogin = !cookie.isNullOrBlank(),
        ).body<JsonObject>()
        val parsed = YouTubeWebApi.parseFeed(json)
        if (parsed.videos.isEmpty() && continuation == null && browseId == "FEwhat_to_watch") {
            // Anonymous sessions without watch history get an empty FEwhat_to_watch prompt; try FEexplore
            val explore = runCatching {
                innerTube.browse(client = WEB, browseId = "FEexplore", setLogin = false).body<JsonObject>()
            }.getOrNull()?.let(YouTubeWebApi::parseFeed)
            if (explore != null && explore.videos.isNotEmpty()) return@runCatching explore
        }
        parsed
    }

    suspend fun videoTools(videoId: String): Result<JsonObject> = runCatching {
        innerTube.player(WEB, videoId, null, null).body<JsonObject>()
    }

    suspend fun ytSearch(
        query: String,
        continuation: String? = null,
        params: String? = null,
        kind: WebKind = WebKind.VIDEO,
    ): Result<YtVideoFeed> = runCatching {
        val json = innerTube.search(
            client = WEB,
            query = if (continuation == null) query else null,
            params = if (continuation == null) params else null,
            continuation = continuation,
        ).body<JsonObject>()
        when (kind) {
            WebKind.CHANNEL -> YouTubeWebApi.parseChannels(json).let { (items, next) ->
                YtVideoFeed(items.map { YtVideoItem(it.channelId, it.title, "Channel", it.channelId,
                    thumbnailUrl = it.avatarUrl, kind = kind) }, continuation = next)
            }
            WebKind.PLAYLIST -> YouTubeWebApi.parsePlaylists(json)
            WebKind.SHORT -> YouTubeWebApi.parseShorts(json).let { page ->
                page.copy(videos = page.videos.map { it.copy(kind = kind) })
            }
            WebKind.LIVE -> YouTubeWebApi.parseFeed(json).let { page ->
                page.copy(videos = page.videos.map { it.copy(kind = kind) })
            }
            else -> YouTubeWebApi.parseFeed(json)
        }
    }

    suspend fun ytWatch(videoId: String): Result<YtWatchInfo> = runCatching {
        val json = innerTube.next(WEB, videoId, null, null, null, null, null).body<JsonObject>()
        YouTubeWebApi.parseWatch(videoId, json)
    }

    suspend fun ytVotes(videoId: String): Result<YtVoteCounts> = runCatching {
        val json = innerTube.returnYouTubeDislike(videoId).body<JsonObject>()
        YtVoteCounts(
            likes = (json["likes"] as? kotlinx.serialization.json.JsonPrimitive)?.content?.toLongOrNull() ?: 0L,
            dislikes = (json["dislikes"] as? kotlinx.serialization.json.JsonPrimitive)?.content?.toLongOrNull() ?: 0L,
            rating = (json["rating"] as? kotlinx.serialization.json.JsonPrimitive)?.content?.toDoubleOrNull() ?: 0.0,
        )
    }

    suspend fun ytChannel(channelId: String, continuation: String? = null): Result<YtChannelInfo> = runCatching {
        val json = innerTube.browse(
            client = WEB,
            browseId = if (continuation == null) channelId else null,
            params = if (continuation == null) "EgZ2aWRlb3PyBgQKAjoA" else null,
            continuation = continuation,
            setLogin = !cookie.isNullOrBlank(),
        ).body<JsonObject>()
        val parsed = YouTubeWebApi.parseChannel(channelId, json)
        if (continuation == null && parsed.videos.isEmpty()) {
            val homeJson = innerTube.browse(
                client = WEB,
                browseId = channelId,
                params = null,
                continuation = null,
                setLogin = !cookie.isNullOrBlank(),
            ).body<JsonObject>()
            val homeParsed = YouTubeWebApi.parseChannel(channelId, homeJson)
            return@runCatching homeParsed.copy(
                title = homeParsed.title.ifBlank { parsed.title },
                handle = homeParsed.handle.ifBlank { parsed.handle },
                subscriberCountText = homeParsed.subscriberCountText.ifBlank { parsed.subscriberCountText },
                avatarUrl = homeParsed.avatarUrl.ifBlank { parsed.avatarUrl },
                bannerUrl = homeParsed.bannerUrl.ifBlank { parsed.bannerUrl },
            )
        }
        parsed
    }

    suspend fun ytSubscribeChannel(channelId: String, subscribe: Boolean) = runCatching {
        check(!cookie.isNullOrBlank())
        val response = if (subscribe) innerTube.subscribeChannel(WEB, channelId)
            else innerTube.unsubscribeChannel(WEB, channelId)
        check(response.status.value in 200..299)
        checkRatingResponse(response.body<JsonObject>())
    }

    suspend fun ytShorts(continuation: String? = null): Result<YtVideoFeed> = runCatching {
        if (visitorData.isNullOrBlank()) {
            refreshVisitorData()
        }
        if (continuation != null) {
            val json = innerTube.search(
                client = WEB,
                query = null,
                params = null,
                continuation = continuation,
            ).body<JsonObject>()
            return@runCatching YouTubeWebApi.parseShorts(json, includeShortVideos = true)
        }
        val (homeJson, searchJson) = coroutineScope {
            val home = async {
                runCatching {
                    innerTube.browse(
                        client = WEB,
                        browseId = "FEwhat_to_watch",
                        setLogin = !cookie.isNullOrBlank(),
                    ).body<JsonObject>()
                }.getOrNull()
            }
            val search = async {
                runCatching {
                    innerTube.search(
                        client = WEB,
                        query = "#shorts",
                        params = null,
                        continuation = null,
                    ).body<JsonObject>()
                }.getOrNull()
            }
            home.await() to search.await()
        }
        val homeShorts = homeJson?.let { YouTubeWebApi.parseShorts(it) } ?: YtVideoFeed(emptyList())
        val searchShorts = searchJson?.let { YouTubeWebApi.parseShorts(it, includeShortVideos = true) } ?: YtVideoFeed(emptyList())
        val merged = LinkedHashMap<String, YtVideoItem>()
        homeShorts.videos.forEach { merged[it.id] = it }
        searchShorts.videos.forEach { merged.putIfAbsent(it.id, it) }
        YtVideoFeed(
            videos = merged.values.toList(),
            continuation = searchShorts.continuation ?: homeShorts.continuation,
        )
    }
}
